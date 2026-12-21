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
        do {
            guard let result = try answer(method, device: device, on: connection) else {
                return connection.fail(
                    frame.id, .unsupportedMethod, "The mock desktop does not simulate this.")
            }
            connection.succeed(frame.id, result)
        } catch {
            connection.fail(frame.id, .internal, "The mock desktop could not build the answer.")
        }
    }

    /// The result of a read method, or nil for one the mock does not simulate.
    private func answer(
        _ method: MobileMethod, device: RegisteredDevice, on connection: MockConnection
    ) throws -> JSONValue? {
        switch method {
        case .hello:
            connection.saidHello = true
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
