import Foundation
import LaneworkProtocol
import Testing

@testable import LaneworkTransport

@Suite("Device revoke")
struct DeviceRevokeTests {
    private func connected(
        capabilities: [String] = ["core", "device.revoke"], behavior: @escaping FakeSocket.Behavior
    ) async -> (Harness, FakeSocket) {
        let harness = Harness()
        let socket = FakeSocket(capabilities: capabilities, behavior: behavior)
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        return (harness, socket)
    }

    @Test func signsAKeyOnlyRequestAndTheCloseAfterItIsExpected() async throws {
        let (harness, socket) = await connected { _ in .resultThenClose(.object([:]), code: 4403) }
        #expect(await harness.client.desktopSupports(Capability.deviceRevoke))

        try await harness.client.revokeThisDevice()

        let sent = await socket.requests(method: "device.revoke")
        #expect(sent.count == 1)
        #expect(sent[0].proof == "proof-1")
        guard case .object(let fields) = sent[0].params else {
            Issue.record("not an object")
            return
        }
        #expect(Set(fields.keys) == ["clientId"])
        // Not a removal to explain and not an error: the supervisor ends quietly.
        await until("idle") { await harness.client.currentState == .idle }
        harness.clock.advance(by: .seconds(3600))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(harness.connector.attempts.count == 1)
        #expect(await harness.client.currentState == .idle)
    }

    @Test func aRefusedRevokeLeavesAnOrdinary4403AsARemoval() async {
        let refusal = ErrorBody(code: .invalid, message: "No.", retryable: false)
        let (harness, socket) = await connected { _ in .failure(refusal) }
        await #expect(throws: (any Error).self) { try await harness.client.revokeThisDevice() }
        await socket.serverClose(code: 4403)
        await until("stopped") { await harness.client.currentState == .stopped(.revokedOrDisabled) }
    }

    @Test func anOlderMacDoesNotListTheCapability() async {
        let (harness, _) = await connected(capabilities: ["core", "sessions.send"]) { _ in
            .result(.object([:]))
        }
        #expect(!(await harness.client.desktopSupports(Capability.deviceRevoke)))
        await harness.client.stop()
    }

    @Test func withoutASocketTheCapabilityReadsAsMissing() async {
        let harness = Harness()
        #expect(!(await harness.client.desktopSupports(Capability.deviceRevoke)))
    }
}
