import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkTransport

@Suite("Request cancellation")
struct RequestCancellationTests {
    @Test func aCancelledRequestLeavesAtOnceAndDropsItsPendingEntryAndTimer() async throws {
        let harness = Harness()
        let socket = FakeSocket { $0.method == "ping" ? .silent : .result(.object([:])) }
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        let params = try await harness.client.encode(PingParams()).params
        let request = Task {
            try await harness.client.perform(
                method: .ping, params: params, clientId: nil, timeout: .seconds(60))
        }
        await until("request on the wire") { await socket.requests(method: "ping").count == 1 }
        #expect(await harness.client.pending.count == 1)

        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        await until("pending entry dropped") { await harness.client.pending.isEmpty }
        await harness.client.stop()
    }
}
