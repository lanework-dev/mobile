import Foundation
import Synchronization

@testable import LaneworkTransport

final class FakeTickets: TicketService, Sendable {
    private struct State {
        var minted = 0
        var failures: [TransportError] = []
        var authorizations: [String] = []
        var endpoints: [Endpoint] = []
        var hostFailures: [String: TransportError] = [:]
    }

    private let state = Mutex(State())

    func failNext(_ error: TransportError) { state.withLock { $0.failures.append(error) } }
    /// Every ticket asked of `host` fails with `error`, until the end of the test.
    func fail(host: String, _ error: TransportError) { state.withLock { $0.hostFailures[host] = error } }
    /// `host` answers again.
    func clear(host: String) { state.withLock { _ = $0.hostFailures.removeValue(forKey: host) } }
    /// The endpoints a ticket was asked of, in order.
    var endpoints: [Endpoint] { state.withLock { $0.endpoints } }
    var minted: Int { state.withLock { $0.minted } }
    var authorizations: [String] { state.withLock { $0.authorizations } }

    func mintTicket(endpoint: Endpoint, authorization: String) async throws -> String {
        try state.withLock { state in
            state.authorizations.append(authorization)
            state.endpoints.append(endpoint)
            if let error = state.hostFailures[endpoint.host] { throw error }
            if !state.failures.isEmpty { throw state.failures.removeFirst() }
            state.minted += 1
            return "tkt-\(state.minted)"
        }
    }
}
