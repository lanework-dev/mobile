import Foundation
import LaneworkProtocol

/// What the mock answers on an open WebSocket. Runs on the desktop's queue.
extension MockDesktop {
    func handle(_ frame: RequestFrame, on connection: MockConnection) {
        guard let device else { return }
        let method = MobileMethod(wire: frame.method)
        if method != .hello && !connection.saidHello {
            return connection.fail(frame.id, .unauthorized, "Say hello first.")
        }
        if method == .deviceRevoke {
            return revoke(frame, device: device, on: connection)
        }
        if method == .sessionsSend, holdsSends {
            return holdSend(frame, device: device, on: connection)
        }
        do {
            guard let result = try answer(method, params: frame.params, device: device, on: connection) else {
                return connection.fail(
                    frame.id, .unsupportedMethod, "The mock desktop does not simulate this.")
            }
            connection.succeed(frame.id, result)
            if method == .hello, connection.namesSendState { replayEnded(on: connection) }
        } catch {
            connection.fail(frame.id, .internal, "The mock desktop could not build the answer.")
        }
    }

    /// The result of a read method, or nil for one the mock does not simulate.
    private func answer(
        _ method: MobileMethod, params: JSONValue, device: RegisteredDevice, on connection: MockConnection
    ) throws -> JSONValue? {
        switch method {
        case .hello:
            connection.saidHello = true
            connection.namesSendState = named(capability: "sessions.send_state", in: params)
            return try MockFixtures.hello(for: device)
        case .ping:
            return .object(["serverTime": .string("2026-12-16T09:30:01.000Z")])
        case .projectsList:
            return try MockFixtures.projects()
        case .sessionsList:
            return try MockFixtures.sessions()
        case .sessionsSubscribe:
            subscriptionCounter += 1
            return try MockFixtures.subscribe(subscription: "sub-\(subscriptionCounter)")
        case .sessionsUnsubscribe:
            return .object([:])
        case .sessionsEarlier:
            return .object(["turns": .array([]), "earlier": .bool(false)])
        case .needsList:
            return .object(["items": .array([])])
        default:
            return nil
        }
    }

    private func named(capability: String, in params: JSONValue) -> Bool {
        guard case .object(let fields) = params, case .array(let list)? = fields["capabilities"] else {
            return false
        }
        return list.contains(.string(capability))
    }

    /// `sessions.send` while held: a valid command proof, then `held: true` with a `sendId` (only to a
    /// phone that named the capability). The same `clientId` gets the same answer.
    private func holdSend(_ frame: RequestFrame, device: RegisteredDevice, on connection: MockConnection) {
        guard let proof = frame.proof,
            let verified = ProofVerifier(device: device)
                .command(compact: proof, method: frame.method, params: frame.params),
            usedProofs.insert(verified.jti).inserted,
            case .object(let fields) = frame.params,
            case .string(let clientId)? = fields["clientId"],
            case .string(let project)? = fields["project"],
            case .string(let conversation)? = fields["conversation"]
        else { return connection.fail(frame.id, .unauthorized, "The command proof was refused.") }
        let sendId =
            heldByClientId[clientId]?.sendId ?? Base64URL.encode(Base64URL.random(bytes: 16))
        heldByClientId[clientId] = HeldPrompt(sendId: sendId, project: project, conversation: conversation)
        var result: [String: JSONValue] = [
            "engine": .object(["state": .string("idle"), "queued": .int(0), "paused": .bool(false)]),
            "held": .bool(true),
        ]
        if connection.namesSendState { result["sendId"] = .string(sendId) }
        connection.succeed(frame.id, .object(result))
    }

    /// `device.revoke`: a valid command proof, then the answer, then the socket closes with 4403.
    private func revoke(_ frame: RequestFrame, device: RegisteredDevice, on connection: MockConnection) {
        guard let proof = frame.proof,
            let verified = ProofVerifier(device: device)
                .command(compact: proof, method: frame.method, params: frame.params),
            usedProofs.insert(verified.jti).inserted
        else { return connection.fail(frame.id, .unauthorized, "The command proof was refused.") }
        ticketRefusal = 403
        connection.succeed(frame.id, .object([:]))
        queue.asyncAfter(deadline: .now() + .milliseconds(100)) { connection.close(.revoked) }
    }
}
