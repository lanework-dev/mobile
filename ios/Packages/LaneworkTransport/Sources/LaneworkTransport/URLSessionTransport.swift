import CryptoKit
import Foundation
import LaneworkPairing
import LaneworkProtocol
import Security
import Synchronization

/// The SPKI pin check. Pure, so it can be tested without a TLS server.
public enum SPKIHash {
    /// The DER prefix of a P-256 SubjectPublicKeyInfo, up to the 65 byte point.
    private static let p256Header = Data([
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A,
        0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ])

    /// SHA-256 of the SPKI DER of a P-256 key given as its X9.63 point (`0x04 || x || y`), or nil
    /// for any other key.
    public static func sha256(ofP256Point point: Data) -> Data? {
        guard point.count == 65, point.first == 0x04 else { return nil }
        return Data(SHA256.hash(data: p256Header + point))
    }

    /// Whether the certificate's key is the pinned one. Trust is by pin only.
    static func matches(certificate: SecCertificate, pin: SPKIPin) -> Bool {
        guard let key = SecCertificateCopyKey(certificate),
            let point = SecKeyCopyExternalRepresentation(key, nil) as Data?,
            let hash = sha256(ofP256Point: point)
        else { return false }
        return (try? pin.verify(serverSPKIHash: hash)) != nil
    }
}

/// The URLSession delegate: checks the pin in the server-trust challenge, reports when a
/// WebSocket opens, and remembers close codes. The system trust store is never asked.
final class PinningDelegate: NSObject, @unchecked Sendable {
    private struct State {
        var mismatch = false
        var opens: [Int: CheckedContinuation<Void, any Error>] = [:]
        var closeCodes: [Int: Int] = [:]
    }

    private let pin: SPKIPin
    private let state = Mutex(State())

    init(pin: SPKIPin) { self.pin = pin }

    func resetMismatch() { state.withLock { $0.mismatch = false } }

    /// True once if a challenge failed the pin since the last reset.
    func takeMismatch() -> Bool {
        // Named, not `$0`: Xcode 26 refuses a shorthand argument inside `defer`.
        state.withLock { state in
            defer { state.mismatch = false }
            return state.mismatch
        }
    }

    func closeCode(of task: URLSessionTask) -> Int? {
        state.withLock { $0.closeCodes[task.taskIdentifier] }
    }

    func waitForOpen(_ task: URLSessionWebSocketTask) async throws {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock { $0.opens[task.taskIdentifier] = continuation }
            task.resume()
        }
    }
}

extension PinningDelegate: URLSessionDelegate, URLSessionTaskDelegate, URLSessionWebSocketDelegate {
    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        // Only the server-trust challenge decides who the Mac is. Anything else (a client
        // certificate request, for one) is not a pin failure: leave it to the system, which has no
        // credential to offer, so a misconfigured server never reads as "This is not your Mac".
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            return (.performDefaultHandling, nil)
        }
        guard let trust = challenge.protectionSpace.serverTrust,
            let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
            let leaf = chain.first,
            SPKIHash.matches(certificate: leaf, pin: pin)
        else {
            state.withLock { $0.mismatch = true }
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        let accepted = `protocol` == TransportSubprotocol.version
        let continuation = state.withLock { $0.opens.removeValue(forKey: webSocketTask.taskIdentifier) }
        if accepted {
            continuation?.resume()
        } else {
            continuation?.resume(throwing: TransportError.badResponse)
            webSocketTask.cancel(with: .protocolError, reason: nil)
        }
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        state.withLock { $0.closeCodes[webSocketTask.taskIdentifier] = closeCode.rawValue }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        // The task is over: drop its close code too, so the map does not grow per reconnect. A
        // late reader falls back to the task's own `closeCode`.
        let continuation = state.withLock {
            $0.closeCodes[task.taskIdentifier] = nil
            return $0.opens.removeValue(forKey: task.taskIdentifier)
        }
        continuation?.resume(throwing: error ?? TransportError.network)
    }
}

/// The real HTTP and WebSocket transport: URLSession with the SPKI pin as the only trust.
public final class URLSessionTransport: SocketConnector, TicketService, Sendable {
    let delegate: PinningDelegate
    let session: URLSession
    let requestTimeout: TimeInterval

    public init(pin: SPKIPin, requestTimeout: TimeInterval = 10) {
        let delegate = PinningDelegate(pin: pin)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.delegate = delegate
        self.requestTimeout = requestTimeout
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// `POST /v1/ticket`, empty body, `Authorization: Lanework-Proof <JWS>`.
    public func mintTicket(endpoint: Endpoint, authorization: String) async throws -> String {
        guard let url = endpoint.url(path: TransportPaths.ticket) else { throw TransportError.badResponse }
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        delegate.resetMismatch()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if delegate.takeMismatch() { throw TransportError.pinMismatch }
            if Task.isCancelled { throw CancellationError() }
            throw TransportError.network
        }
        guard let http = response as? HTTPURLResponse else { throw TransportError.badResponse }
        guard http.statusCode == 200 else { throw TransportError.ticketRefused(status: http.statusCode) }
        struct TicketAnswer: Decodable { let ticket: String }
        guard let answer = try? JSONDecoder().decode(TicketAnswer.self, from: data), !answer.ticket.isEmpty
        else { throw TransportError.badResponse }
        return answer.ticket
    }

    /// Opens `wss://host:port/v1/socket` offering `lw.v1, ticket.<ticket>`. The ticket
    /// travels only in `Sec-WebSocket-Protocol`.
    public func open(endpoint: Endpoint, subprotocols: [String]) async throws -> any TransportSocket {
        guard let url = endpoint.url(scheme: "wss", path: TransportPaths.socket) else {
            throw TransportError.badResponse
        }
        delegate.resetMismatch()
        let task = session.webSocketTask(with: url, protocols: subprotocols)
        task.maximumMessageSize = MobileLimits.frameBytes + 16 * 1024
        do {
            try await withTaskCancellationHandler {
                try await delegate.waitForOpen(task)
            } onCancel: {
                task.cancel()
            }
        } catch {
            if delegate.takeMismatch() { throw TransportError.pinMismatch }
            if Task.isCancelled { throw CancellationError() }
            throw error as? TransportError ?? TransportError.network
        }
        return URLSessionSocket(task: task, delegate: delegate)
    }
}

/// A `URLSessionWebSocketTask` as a ``TransportSocket``.
final class URLSessionSocket: TransportSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let delegate: PinningDelegate

    init(task: URLSessionWebSocketTask, delegate: PinningDelegate) {
        self.task = task
        self.delegate = delegate
    }

    func send(_ text: String) async throws {
        do {
            try await task.send(.string(text))
        } catch {
            throw await closure()
        }
    }

    func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return (String(bytes: data, encoding: .utf8) ?? "")
            @unknown default: return ""
            }
        } catch {
            throw await closure()
        }
    }

    func close(code: Int) async {
        task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
    }

    /// The close code, if the peer sent one. The delegate callback can trail the failed
    /// read by a moment, so look once more before giving up.
    private func closure() async -> SocketClosure {
        if let code = knownCode() { return SocketClosure(code: code) }
        try? await Task.sleep(for: .milliseconds(50))
        return SocketClosure(code: knownCode())
    }

    private func knownCode() -> Int? {
        if let code = delegate.closeCode(of: task), code != 0 { return code }
        let raw = task.closeCode.rawValue
        return raw == 0 ? nil : raw
    }
}
