import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkTransport
import Observation

/// Why pairing did not finish. Holds text for the user, never the link, the code or the pin.
public enum PairingFailure: Equatable, Sendable {
    case invalidLink(String)
    /// The 15 minute window ran out on the phone.
    case expiredLink
    case cameraDenied
    case cameraRestricted
    /// The Mac says the code is expired, used or not the open one.
    case codeClosed
    /// The person clicked Deny on the Mac.
    case denied
    /// Nobody answered on the Mac in time.
    case timedOut
    /// The server key is not the pinned one, or it is another desktop. A hard stop.
    case pinMismatch
    case deviceLimit
    case rateLimited
    /// The answer to Allow never arrived.
    case connectionLost
    /// Face ID, Touch ID or the passcode was cancelled.
    case authenticationCancelled
    case keyUnavailable
    case saveFailed
    /// The Macs this iPhone already knows could not be read, so a replacement could not be checked.
    case savedDesktopsUnreadable
    case unexpectedAnswer

    public var message: String {
        switch self {
        case .invalidLink(let text): text
        case .expiredLink: "This pairing code has expired. Make a new one on your Mac."
        case .cameraDenied: "Camera access is off. Allow it in Settings, or paste the link instead."
        case .cameraRestricted:
            "The camera is restricted on this iPhone. Paste the pairing link instead."
        case .codeClosed: "This pairing code is no longer valid. Make a new one on your Mac."
        case .denied: "Your Mac declined the pairing. Make a new code to try again."
        case .timedOut: "Your Mac did not answer in time. Make a new code and try again."
        case .pinMismatch:
            "The device that answered is not the Mac in this pairing link. Nothing was sent or saved."
        case .deviceLimit: "Your Mac cannot pair another phone. Remove one in its mobile settings."
        case .rateLimited: "Too many tries. Wait a minute, then make a new code."
        case .connectionLost:
            "The connection to your Mac dropped before you allowed it. Make a new code and try again."
        case .authenticationCancelled: "Pairing needs Face ID or your passcode. Try again."
        case .keyUnavailable: "This iPhone could not create its device key."
        case .saveFailed:
            "Pairing worked but could not be saved on this iPhone. "
                + "Remove the phone on your Mac and pair again."
        case .savedDesktopsUnreadable:
            "This iPhone could not read the Macs it already knows, so nothing was sent. Try again."
        case .unexpectedAnswer:
            "Your Mac sent an answer this app does not understand. Update both apps and try again."
        }
    }
}

/// Where a running pairing is.
public enum PairingStep: Equatable, Sendable {
    /// Making the device key and asking the Mac for a fresh nonce.
    case connecting
    /// Waiting for the iOS local network prompt.
    case allowingLocalNetwork
    /// The Mac cannot be reached. The phone tries again until the code expires.
    case waitingForNetwork
    /// The request is with the Mac. `sas` is "123 456"; the person checks it and clicks Allow there.
    case waitingForAllow(sas: String)
}

/// State of the pairing screen: scan or paste, confirm, then the live flow
/// (connect, show the SAS, wait for Allow, save).
///
/// ```text
/// idle -> scanning -> confirming -> [replacing ->] pairing(connecting | allowingLocalNetwork
///                                         | waitingForNetwork
///                                         | waitingForAllow) -> paired
///                          any step -> failed(reason)      cancel -> idle
/// ```
@MainActor
@Observable
public final class PairingModel {
    public enum Phase: Equatable {
        case idle
        case scanning
        case failed(PairingFailure)
        case confirming(PairingAttempt)
        /// The link names a desktop already saved, with another key or address. Nothing has been
        /// sent; the person must confirm (`confirmReplacement`) or cancel.
        case replacing(PairingAttempt, saved: PinnedDesktop, change: DesktopReplacement)
        case pairing(PairingAttempt, PairingStep)
        case paired(PinnedDesktop)
    }

    public private(set) var phase: Phase = .idle
    public var pastedText = ""
    /// Set when the device key was replaced, so the person knows why the Mac must be paired again.
    public internal(set) var securityUpdateMessage: String?
    /// Called once after the desktop was saved. The app opens the shell here.
    public var onPaired: (@MainActor (PinnedDesktop) async -> Void)?

    private let camera: any CameraAuthorizing
    private let keyStore: any DeviceKeyStore
    private let pinned: any PinnedDesktopStore
    private let services: @Sendable (SPKIPin) -> any PairingService
    private let localNetwork: any LocalNetworkAuthorizing
    private let deviceName: String
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let retryDelay: Duration
    let securityNotice: SecurityUpdateNotice?
    private var flow: Task<Void, Never>?

    public init(
        camera: any CameraAuthorizing = SystemCameraAuthorizer(),
        keyStore: any DeviceKeyStore = KeychainDeviceKeyStore(),
        pinned: any PinnedDesktopStore = KeychainPinnedDesktopStore(),
        services: @escaping @Sendable (SPKIPin) -> any PairingService = { URLSessionTransport(pin: $0) },
        localNetwork: any LocalNetworkAuthorizing = SystemLocalNetworkAuthorizer(),
        deviceName: String = "iPhone",
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        retryDelay: Duration = .seconds(3),
        securityNotice: SecurityUpdateNotice? = nil
    ) {
        self.camera = camera
        self.keyStore = keyStore
        self.pinned = pinned
        self.services = services
        self.localNetwork = localNetwork
        self.deviceName = String(deviceName.prefix(60))
        self.now = now
        self.sleep = sleep
        self.retryDelay = retryDelay
        self.securityNotice = securityNotice
        securityUpdateMessage = securityNotice?.isPending == true ? SecurityUpdateNotice.message : nil
    }

    /// Opens the scanner when the camera may be used, else shows why not.
    public func startScanning() async {
        switch camera.status() {
        case .authorized:
            phase = .scanning
        case .notDetermined:
            phase = await camera.requestAccess() ? .scanning : .failed(.cameraDenied)
        case .denied:
            phase = .failed(.cameraDenied)
        case .restricted:
            phase = .failed(.cameraRestricted)
        }
    }

    public func stopScanning() {
        if phase == .scanning { phase = .idle }
    }

    /// Text from the scanner. Ignored unless the scanner is open, so a burst of
    /// repeated detections handles the first one only.
    public func handleScanned(_ text: String) {
        guard phase == .scanning else { return }
        accept(text)
    }

    public func submitPasted() {
        accept(pastedText)
    }

    /// Drops a confirmation (or a replacement warning) whose code is past its window.
    public func refreshExpiry() {
        switch phase {
        case .confirming(let attempt), .replacing(let attempt, _, _):
            if attempt.isExpired(at: now()) { phase = .failed(.expiredLink) }
        default:
            break
        }
    }

    /// Back to the start screen. Stops a running flow; that hangs up on the Mac, which closes the code.
    public func reset() {
        flow?.cancel()
        flow = nil
        pastedText = ""
        phase = .idle
    }

    /// Starts pairing with the desktop in the confirmed link. Does nothing in any other phase.
    public func connect() {
        guard case .confirming(let attempt) = phase else { return }
        start(attempt, replacing: nil)
    }

    /// Goes on with a link that replaces a saved desktop, after the person confirmed the warning.
    public func confirmReplacement() {
        guard case .replacing(let attempt, let saved, _) = phase else { return }
        start(attempt, replacing: saved)
    }

    /// Runs `confirmReplacement` to its end. Public so a test can await it.
    public func confirmReplacementAndWait() async {
        confirmReplacement()
        await flow?.value
    }

    private func start(_ attempt: PairingAttempt, replacing approved: PinnedDesktop?) {
        flow?.cancel()
        flow = Task { [weak self] in await self?.run(attempt, replacing: approved) }
    }

    /// Runs the flow to its end. Public so a test can await it.
    public func connectAndWait() async {
        connect()
        await flow?.value
    }

    private func accept(_ text: String) {
        do {
            let link = try PairingLink(parsing: text)
            let attempt = PairingAttempt(link: link, openedAt: now())
            pastedText = ""
            phase = .confirming(attempt)
        } catch let error as PairingError {
            phase = .failed(Self.failure(for: error))
        } catch {
            phase = .failed(.invalidLink("This is not a Lanework pairing link."))
        }
    }

    private static func failure(for error: PairingError) -> PairingFailure {
        if error == .expiredCode { return .expiredLink }
        return .invalidLink(error.errorDescription ?? "This is not a Lanework pairing link.")
    }
}

// MARK: - The flow

extension PairingModel {
    private enum Reached {
        case desktop(Endpoint, PublicHello)
        case unreachable
        case failed(PairingFailure)
    }

    /// `approved` is the saved record the person agreed to replace, if any.
    private func run(_ attempt: PairingAttempt, replacing approved: PinnedDesktop?) async {
        let link = attempt.link
        if attempt.isExpired(at: now()) { return fail(.expiredLink) }
        do {
            guard try await mayReplaceSaved(attempt, approved: approved) else { return }
            phase = .pairing(attempt, .connecting)
            let key: any DeviceSigningKey
            do {
                key = try await keyStore.loadOrCreateKey()
            } catch {
                return fail(.keyUnavailable)
            }
            let service = services(link.pin)
            let hosts = [link.name, link.host].compactMap { $0 }.reduce(into: [String]()) {
                if !$0.contains($1) { $0.append($1) }
            }
            if hosts.contains(where: LocalAddress.needsLocalNetwork) {
                phase = .pairing(attempt, .allowingLocalNetwork)
                await localNetwork.prepare(host: link.host, port: link.port)
                phase = .pairing(attempt, .connecting)
            }
            guard let (endpoint, hello) = try await reachDesktop(attempt, hosts: hosts, service: service)
            else {
                return
            }
            guard hello.desktopId == link.desktopId else { return fail(.pinMismatch) }
            guard hello.pairingOpen else { return fail(.codeClosed) }
            try await pair(attempt, key: key, endpoint: endpoint, hello: hello, service: service)
        } catch is CancellationError {
            return
        } catch {
            fail(.unexpectedAnswer)
        }
    }

    /// Before anything is sent: a link for a known desktop id with another pin or address must not
    /// silently replace it (S3), since the id is public. Same pin and address is a normal re-pair.
    /// Returns false after it has shown the warning or a failure.
    private func mayReplaceSaved(_ attempt: PairingAttempt, approved: PinnedDesktop?) async throws -> Bool {
        let saved: PinnedDesktop?
        do {
            saved = try await pinned.desktop(id: attempt.link.desktopId)
        } catch {
            fail(.savedDesktopsUnreadable)
            return false
        }
        try Task.checkCancellation()
        if let saved, saved != approved, let change = DesktopReplacement.between(saved, and: attempt.link) {
            phase = .replacing(attempt, saved: saved, change: change)
            return false
        }
        return true
    }

    /// Asks `hello` on each host, name first. When none answers it waits for the network and
    /// tries again until the code expires. Returns nil after it has set a failure.
    private func reachDesktop(
        _ attempt: PairingAttempt, hosts: [String], service: any PairingService
    ) async throws -> (Endpoint, PublicHello)? {
        while true {
            if attempt.isExpired(at: now()) {
                fail(.expiredLink)
                return nil
            }
            switch try await firstHello(hosts: hosts, port: attempt.link.port, service: service) {
            case .desktop(let endpoint, let hello):
                return (endpoint, hello)
            case .failed(let failure):
                fail(failure)
                return nil
            case .unreachable:
                phase = .pairing(attempt, .waitingForNetwork)
                try await sleep(retryDelay)
                phase = .pairing(attempt, .connecting)
            }
        }
    }

    private func firstHello(
        hosts: [String], port: UInt16, service: any PairingService
    ) async throws -> Reached {
        for host in hosts {
            let endpoint = Endpoint(host: host, port: port)
            do {
                return .desktop(endpoint, try await service.hello(endpoint: endpoint))
            } catch PairingHTTPError.pinMismatch {
                return .failed(.pinMismatch)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        return .unreachable
    }

    private func pair(
        _ attempt: PairingAttempt, key: any DeviceSigningKey, endpoint: Endpoint, hello: PublicHello,
        service: any PairingService
    ) async throws {
        let link = attempt.link
        let signature: String
        do {
            signature = try await PairProof.encodedSignature(
                code: link.code, serverNonceText: hello.nonce, key: key)
        } catch PairingError.signingFailed {
            return fail(.authenticationCancelled)
        } catch {
            return fail(.unexpectedAnswer)
        }
        let sas = ShortAuthString.display(code: link.code, devicePublicKey: key.publicKey, pin: link.pin)
        phase = .pairing(attempt, .waitingForAllow(sas: sas))
        let request = PairRequest(
            clientId: MobileID.make(), codeId: link.codeId, secret: link.code.rawValue,
            deviceName: deviceName, devicePublicKey: key.publicKey.jwk, nonce: hello.nonce,
            signature: signature)
        let result: PairResult
        do {
            result = try await service.pair(endpoint: endpoint, request: request)
        } catch let error as PairingHTTPError {
            return fail(Self.failure(for: error))
        }
        guard result.desktop.id == link.desktopId else { return fail(.pinMismatch) }
        let desktop = PinnedDesktop(link: link, name: result.desktop.name, deviceId: result.device.id)
        do {
            try await pinned.save(desktop)
        } catch {
            return fail(.saveFailed)
        }
        securityNotice?.clear()
        securityUpdateMessage = nil
        phase = .paired(desktop)
        await onPaired?(desktop)
    }

    private func fail(_ failure: PairingFailure) {
        phase = .failed(failure)
    }

    private static func failure(for error: PairingHTTPError) -> PairingFailure {
        switch error {
        case .pinMismatch: .pinMismatch
        case .network: .connectionLost
        case .badResponse, .invalid: .unexpectedAnswer
        case .closed, .rejected: .codeClosed
        case .denied: .denied
        case .timedOut: .timedOut
        case .deviceLimit: .deviceLimit
        case .rateLimited: .rateLimited
        }
    }
}
