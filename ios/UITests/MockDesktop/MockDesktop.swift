import CryptoKit
import Foundation
import LaneworkPairing
import LaneworkProtocol
import LaneworkTransport
import Network

/// A stand-in for the Lanework desktop's mobile gateway, for the UI smoke tests.
///
/// It runs inside the UI test runner, on the simulator's loopback, so the app reaches it with
/// no extra process and no port to manage. It speaks the real wire format: HTTPS with a
/// self-signed P-256 certificate (the phone pins its SPKI hash), `GET /v1/hello`,
/// `POST /v1/pair` (held until ``allowPairing()``, like the Allow click on the Mac),
/// `POST /v1/ticket` with a verified proof, and the `lw.v1` WebSocket with `hello`, `ping`,
/// `projects.list`, `sessions.list`, `sessions.subscribe`, `sessions.unsubscribe`,
/// `sessions.earlier`, `needs.list` and `device.revoke`. The close codes 4401, 4403 and 4409 come
/// from ``closeSockets(_:)`` (4409 also when a second socket of the same device opens).
///
/// Not simulated, and answered with `unsupported_method`: `sessions.send`, `sessions.stop`,
/// `permission.answer`, the assistant and the board. See docs/ui-testing.md.
///
/// All state lives on one serial queue; the public members are safe to call from a test.
final class MockDesktop: @unchecked Sendable {
    /// Why the mock closes its sockets, with the close code and `closing` reason the desktop uses.
    enum Closing {
        case reauth, revoked, killSwitch, replaced, shutdown

        var code: Int {
            switch self {
            case .reauth: 4401
            case .revoked, .killSwitch: 4403
            case .replaced: 4409
            case .shutdown: 1001
            }
        }

        var reason: String {
            switch self {
            case .reauth: "reauth"
            case .revoked: "revoked"
            case .killSwitch: "kill_switch"
            case .replaced: "replaced"
            case .shutdown: "shutdown"
            }
        }
    }

    /// A prompt the mock holds: what the `send_state` event names.
    struct HeldPrompt {
        let sendId: String
        let project: String
        let conversation: String
    }

    /// A held prompt that ended, kept for the replay after a `hello`.
    struct EndedPrompt {
        let sendId: String
        let project: String
        let conversation: String
        let state: String

        init(held: HeldPrompt, state: String) {
            sendId = held.sendId
            project = held.project
            conversation = held.conversation
            self.state = state
        }
    }

    private struct PendingPairing {
        let connection: MockConnection
        let device: RegisteredDevice
    }

    let queue = DispatchQueue(label: "dev.lanework.mock-desktop")
    private let identity: MockIdentity
    private let code: String
    private let codeId = Base64URL.encode(Base64URL.random(bytes: 16))
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: MockConnection] = [:]

    private var nonce: (value: Data, issued: Date)?
    private var codeUsed = false
    private var pending: PendingPairing?
    private var sasShown: String?
    var device: RegisteredDevice?
    private var tickets: [String: Date] = [:]
    var usedProofs: Set<String> = []
    var ticketRefusal: Int?
    var subscriptionCounter = 0
    /// `sessions.send` answers `held: true` with a `sendId` while this is set (and a signed proof
    /// comes with it). Set it through ``holdSends(_:)``.
    var holdsSends = false
    /// Held prompts by `clientId`, so a retry with the same key gets the same `sendId`.
    var heldByClientId: [String: HeldPrompt] = [:]
    /// How each held prompt ended; the desktop keeps these and replays them after a `hello`.
    var endedSends: [EndedPrompt] = []
    private var boundPort: UInt16 = 0

    init() throws {
        identity = try MockIdentity()
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        code = String((0..<PairingCode.length).map { _ in alphabet.randomElement() ?? "A" })
    }

    // MARK: Test API

    /// Starts listening on 127.0.0.1 and returns once the port is known.
    func start() throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity.identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.boundPort = listener.port?.rawValue ?? 0
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        self.listener = listener
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, queue.sync(execute: { boundPort }) != 0 else {
            throw MockError.listener("did not start")
        }
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            connections.values.forEach { $0.cancel() }
            connections = [:]
        }
    }

    var port: UInt16 { queue.sync { boundPort } }

    /// The link the Mac's QR code would carry (`docs/pairing-and-auth.md`, Pairing flow).
    var pairingLink: String {
        "lanework://pair?v=1&id=\(codeId)&h=127.0.0.1&p=\(port)"
            + "#c=\(code)&k=\(identity.pin)&d=\(MockFixtures.desktopId)"
    }

    /// The six digits the Mac shows once a verified pair request is waiting for Allow
    /// (`123 456`); nil before that.
    var shownSAS: String? { queue.sync { sasShown } }

    /// The Allow click on the Mac: answers the waiting `POST /v1/pair`.
    func allowPairing() {
        queue.async { [self] in
            guard let pending else { return }
            self.pending = nil
            codeUsed = true
            device = pending.device
            if let body = try? Self.encode([
                "device": MockFixtures.device(pending.device), "desktop": MockFixtures.desktop(),
                "capabilities": .array(MockFixtures.capabilities.map(JSONValue.string)),
                "serverTime": .string("2026-12-16T09:30:00.000Z"),
            ]) {
                pending.connection.respond(status: 200, json: body)
            }
        }
    }

    /// The Deny click: answers the waiting `POST /v1/pair` with 403.
    func denyPairing() {
        queue.async { [self] in
            pending?.connection.respond(status: 403, json: Data(#"{"error":"pair_denied"}"#.utf8))
            pending = nil
        }
    }

    /// Sends `closing` with the reason, then the close frame, on every open socket. A revoke or the
    /// kill switch also makes the next ticket answer 403, as the real desktop does.
    func closeSockets(_ closing: Closing) {
        queue.async { [self] in
            if closing == .revoked || closing == .killSwitch { ticketRefusal = 403 }
            connections.values.forEach { $0.close(closing) }
        }
    }

    /// Turns on the held-prompt scenario: `sessions.send` answers `held: true` and a `sendId`.
    func holdSends(_ enabled: Bool = true) {
        queue.async { [self] in holdsSends = enabled }
    }

    /// The held prompt with `clientId` ends (`sent`, `denied`, `expired` or `failed`): the desktop
    /// remembers it and sends `send_state` to every open socket that named the capability.
    func endHeld(clientId: String, state: String) {
        queue.async { [self] in
            guard let held = heldByClientId[clientId],
                !endedSends.contains(where: { $0.sendId == held.sendId })
            else { return }
            let ended = EndedPrompt(held: held, state: state)
            endedSends.append(ended)
            connections.values.filter(\.namesSendState).forEach {
                $0.event("send_state", Self.sendStateData(ended))
            }
        }
    }

    /// The same ended prompts again, oldest first, as the desktop does right after a `hello`.
    func replayEnded(on connection: MockConnection) {
        for item in endedSends { connection.event("send_state", Self.sendStateData(item)) }
    }

    static func sendStateData(_ item: EndedPrompt) -> JSONValue {
        .object([
            "sendId": .string(item.sendId), "project": .string(item.project),
            "conversation": .string(item.conversation), "state": .string(item.state),
        ])
    }

    /// Makes `POST /v1/ticket` answer with this status (401 or 403) until set back to nil.
    func refuseTickets(status: Int?) {
        queue.async { [self] in ticketRefusal = status }
    }

    /// How many WebSockets are open.
    var openSocketCount: Int { queue.sync { connections.values.filter { $0.isSocket }.count } }

    // MARK: Connections (all on `queue`)

    private func accept(_ connection: NWConnection) {
        let wrapped = MockConnection(connection: connection, desktop: self)
        connections[ObjectIdentifier(wrapped)] = wrapped
        wrapped.start()
    }

    func connectionEnded(_ connection: MockConnection) {
        connections[ObjectIdentifier(connection)] = nil
        if pending?.connection === connection { pending = nil }  // the phone hung up before Allow
    }

    func route(_ request: HTTPRequest, on connection: MockConnection) {
        switch (request.method, request.path) {
        case ("GET", "/v1/hello"): publicHello(on: connection)
        case ("POST", "/v1/pair"): pair(request, on: connection)
        case ("POST", "/v1/ticket"): mintTicket(request, on: connection)
        case ("GET", "/v1/socket"): upgrade(request, on: connection)
        default: connection.respond(status: 404, json: Data(#"{"error":"not_found"}"#.utf8))
        }
    }

    private func publicHello(on connection: MockConnection) {
        let fresh = Base64URL.random(bytes: 32)
        nonce = (fresh, Date())
        let open = !codeUsed && pending == nil
        guard
            let body = try? Self.encode(
                MockFixtures.publicHello(nonce: Base64URL.encode(fresh), pairingOpen: open))
        else { return connection.respond(status: 500, json: nil) }
        connection.respond(status: 200, json: body)
    }

    /// Checks the code, the nonce and the proof of possession, shows the SAS, and then waits for
    /// ``allowPairing()``. A wrong or used code gets the same 404 a real desktop gives.
    private func pair(_ request: HTTPRequest, on connection: MockConnection) {
        guard let body = try? JSONDecoder().decode(PairRequest.self, from: request.body),
            !codeUsed, pending == nil, body.codeId == codeId, body.secret == code,
            let issued = nonce, Base64URL.encode(issued.value) == body.nonce,
            Date().timeIntervalSince(issued.issued) <= 60
        else { return connection.respond(status: 404, json: Data(#"{"error":"pairing_closed"}"#.utf8)) }
        nonce = nil  // single use
        guard body.devicePublicKey.kty == "EC", body.devicePublicKey.crv == "P-256",
            let x = Base64URL.decode(body.devicePublicKey.x),
            let y = Base64URL.decode(body.devicePublicKey.y),
            x.count == 32, y.count == 32,
            let signature = Base64URL.decode(body.signature),
            let proofKey = try? P256.Signing.PublicKey(x963Representation: Data([0x04]) + x + y),
            let ecdsa = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
            // "lw-pair-v1" || code || nonce || x || y
            proofKey.isValidSignature(
                ecdsa, for: Data("lw-pair-v1".utf8) + Data(code.utf8) + issued.value + x + y),
            let pairingCode = try? PairingCode(code), let pin = try? SPKIPin(encoded: identity.pin),
            let key = try? DevicePublicKey(x963: Data([0x04]) + x + y)
        else { return connection.respond(status: 401, json: Data(#"{"error":"pairing_failed"}"#.utf8)) }
        sasShown = ShortAuthString.display(code: pairingCode, devicePublicKey: key, pin: pin)
        guard let id = try? MockFixtures.deviceId() else { return connection.respond(status: 500, json: nil) }
        pending = PendingPairing(
            connection: connection,
            device: RegisteredDevice(id: id, name: String(body.deviceName.prefix(60)), x: x, y: y))
    }

    private func mintTicket(_ request: HTTPRequest, on connection: MockConnection) {
        if let ticketRefusal {
            return connection.respond(status: ticketRefusal, json: Data(#"{"error":"refused"}"#.utf8))
        }
        guard let device, let header = request.headers["authorization"],
            let verified = ProofVerifier(device: device).ticket(authorization: header),
            usedProofs.insert(verified.jti).inserted
        else { return connection.respond(status: 401, json: Data(#"{"error":"unauthorized"}"#.utf8)) }
        let ticket = Base64URL.encode(Base64URL.random(bytes: 32))
        tickets[ticket] = Date()
        let body = Data(#"{"ticket":"\#(ticket)"}"#.utf8)
        connection.respond(status: 200, json: body)
    }

    /// `GET /v1/socket` offering `lw.v1, ticket.<ticket>`: a valid, unused ticket under a minute old.
    private func upgrade(_ request: HTTPRequest, on connection: MockConnection) {
        let offered = (request.headers["sec-websocket-protocol"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let device, offered.contains(TransportSubprotocol.version),
            let ticket = offered.first(where: { $0.hasPrefix(TransportSubprotocol.ticketPrefix) })?
                .dropFirst(TransportSubprotocol.ticketPrefix.count),
            let issued = tickets.removeValue(forKey: String(ticket)),
            Date().timeIntervalSince(issued) <= 60,
            request.headers["upgrade"]?.lowercased() == "websocket",
            let key = request.headers["sec-websocket-key"]
        else { return connection.respond(status: 401, json: Data(#"{"error":"unauthorized"}"#.utf8)) }
        // One socket per device: the newer one replaces the older.
        for other in connections.values where other.isSocket && other !== connection {
            other.close(.replaced)
        }
        connection.becomeSocket(deviceId: device.id, acceptKey: key)
    }

    static func encode(_ members: [String: JSONValue]) throws -> Data {
        try JSONEncoder().encode(JSONValue.object(members))
    }

    static func encode(_ value: JSONValue) throws -> Data {
        try JSONEncoder().encode(value)
    }
}
