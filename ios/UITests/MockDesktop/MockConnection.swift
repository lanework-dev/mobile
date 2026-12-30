import Foundation
import LaneworkProtocol
import Network

/// One TCP/TLS connection of the mock: first an HTTP request, and after a valid upgrade a
/// WebSocket. Every method runs on the desktop's queue.
final class MockConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let desktop: MockDesktop
    private var buffer = Data()
    private(set) var isSocket = false
    private var finished = false
    /// Whether `hello` was answered on this socket.
    /// The phone named `sessions.send_state` in its `hello`: only then does the desktop send the event.
    var namesSendState = false
    var saidHello = false

    init(connection: NWConnection, desktop: MockDesktop) {
        self.connection = connection
        self.desktop = desktop
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: desktop.connectionEnded(self)
            default: break
            }
        }
        connection.start(queue: desktop.queue)
        receive()
    }

    func cancel() { connection.cancel() }

    private func receive() {
        let limit = 64 * 1024
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [self] data, _, done, error in
            if let data, !data.isEmpty {
                buffer.append(data)
                process()
            }
            if error != nil || done {
                connection.cancel()
                return
            }
            receive()
        }
    }

    private func process() {
        if isSocket {
            while let frame = WebSocketFrame.parse(&buffer) { handle(frame) }
        } else if let (request, consumed) = HTTPRequest.parse(buffer) {
            buffer.removeFirst(consumed)
            desktop.route(request, on: self)
        }
    }

    // MARK: HTTP

    /// Answers the HTTP request and hangs up.
    func respond(status: Int, json: Data?) {
        guard !finished else { return }
        finished = true
        connection.send(
            content: HTTPResponse.make(status: status, json: json),
            completion: .contentProcessed { [self] _ in connection.cancel() })
    }

    /// Switches to WebSocket framing with the `lw.v1` subprotocol.
    func becomeSocket(deviceId: String, acceptKey: String) {
        isSocket = true
        let head = HTTPResponse.make(
            status: 101,
            extraHeaders: [
                ("Upgrade", "websocket"), ("Connection", "Upgrade"),
                ("Sec-WebSocket-Accept", WebSocketFrame.acceptValue(forKey: acceptKey)),
                ("Sec-WebSocket-Protocol", "lw.v1"),
            ])
        connection.send(content: head, completion: .idempotent)
        process()
    }

    // MARK: WebSocket

    private func handle(_ frame: WebSocketFrame.Incoming) {
        switch frame.opcode {
        case 0x1:
            guard let envelope = try? JSONDecoder().decode(MobileEnvelope.self, from: frame.payload),
                case .request(let request) = envelope
            else { return }
            desktop.handle(request, on: self)
        case 0x8:
            connection.send(
                content: WebSocketFrame.close(code: 1000),
                completion: .contentProcessed { [self] _ in connection.cancel() })
        case 0x9:
            connection.send(content: WebSocketFrame.pong(frame.payload), completion: .idempotent)
        default:
            break
        }
    }

    private func send(_ envelope: MobileEnvelope) {
        guard isSocket, let data = try? JSONEncoder().encode(envelope) else { return }
        connection.send(
            content: WebSocketFrame.text(String(bytes: data, encoding: .utf8) ?? ""), completion: .idempotent)
    }

    /// An event on no subscription (`send_state`).
    func event(_ name: String, _ data: JSONValue) {
        send(.event(EventFrame(event: name, data: data)))
    }

    func succeed(_ id: String, _ result: JSONValue) {
        send(.response(ResponseFrame(id: id, outcome: .success(result))))
    }

    func fail(_ id: String, _ code: ErrorCode, _ message: String) {
        let body = ErrorBody(code: code, message: message, retryable: false)
        send(.response(ResponseFrame(id: id, outcome: .failure(body))))
    }

    /// The `closing` event, then the close frame with the desktop's code for that reason.
    func close(_ closing: MockDesktop.Closing) {
        guard isSocket, !finished else { return }
        finished = true
        send(.event(EventFrame(event: "closing", data: .object(["reason": .string(closing.reason)]))))
        connection.send(
            content: WebSocketFrame.close(code: closing.code),
            completion: .contentProcessed { [self] _ in connection.cancel() })
    }
}
