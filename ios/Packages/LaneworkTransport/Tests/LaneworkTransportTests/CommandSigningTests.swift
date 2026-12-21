import Foundation
import LaneworkPairing
import LaneworkProtocol
import Testing

@testable import LaneworkTransport

@Suite("Command signing")
struct CommandSigningTests {
    private func jwsParts(_ proof: String) throws -> (header: [String: Any], payload: [String: Any]) {
        let pieces = proof.split(separator: ".").map(String.init)
        try #require(pieces.count == 3)
        func object(_ text: String) throws -> [String: Any] {
            var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
                of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            let data = try #require(Data(base64Encoded: base64))
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        return (try object(pieces[0]), try object(pieces[1]))
    }

    @Test func ticketAndCommandProofsShareOneAuthorisation() async throws {
        let prompts = PromptCounter()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        _ = try await signer.ticketAuthorization()
        let params: JSONValue = .object(["clientId": .string("6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F")])
        let first = try await signer.commandProof(method: .sessionsStop, clientId: "cid", params: params)
        let second = try await signer.commandProof(method: .sessionsStop, clientId: "cid", params: params)
        #expect(prompts.prompts == 1)
        #expect(first != second)

        let (header, payload) = try jwsParts(first)
        #expect(header["typ"] as? String == "lw-command+jwt" && header["kid"] as? String == "dev")
        #expect(payload["method"] as? String == "sessions.stop" && payload["cid"] as? String == "cid")
        #expect(payload["htm"] as? String == "WS" && payload["htu"] as? String == "/v1/socket")
        #expect(Set(payload.keys) == ["htm", "htu", "iat", "jti", "did", "jkt", "method", "cid", "ph"])
    }

    @Test func aCancelledAuthorisationIsACancelledError() async {
        let prompts = PromptCounter()
        prompts.refuseNext()
        let signer = LaunchSigner(deviceId: "dev") { try prompts.ask() }
        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await signer.commandProof(method: .sessionsSend, clientId: "c", params: .object([:]))
        }
    }

    @Test func aCancelledSignatureSendsNothingAndQueuesNothing() async throws {
        let harness = Harness(signer: { _, _, _ in throw TransportError.authenticationCancelled })
        let socket = FakeSocket(capabilities: ["core"]) { _ in .result(.object([:])) }
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }

        await #expect(throws: TransportError.authenticationCancelled) {
            _ = try await harness.client.request(
                SessionsStopParams(clientId: MobileID.make(), project: "p", conversation: "c"))
        }
        #expect(await socket.requests(method: "sessions.stop").isEmpty)
        #expect(await harness.client.pendingOutbox.isEmpty)
        await harness.client.stop()
    }

    @Test func aQueuedSendThatCannotBeSignedLeavesTheQueue() async throws {
        let harness = Harness(signer: { _, _, _ in throw TransportError.authenticationCancelled })
        let socket = FakeSocket(capabilities: ["core"]) { _ in .result(.object([:])) }
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        let notices = await harness.client.notices()

        let clientId = try await harness.client.enqueue(send(text: "hi"))
        var iterator = notices.makeAsyncIterator()
        while let notice = await iterator.next() {
            if case .outboxRejected(let id, let code) = notice {
                #expect(id == clientId && code == "cancelled")
                break
            }
        }
        #expect(await harness.client.pendingOutbox.isEmpty)
        #expect(await socket.requests(method: "sessions.send").isEmpty)
        await harness.client.stop()
    }

    @Test func aSignerThatFailsOtherwiseStaysProofFailed() async throws {
        struct Broken: Error {}
        let harness = Harness(signer: { _, _, _ in throw Broken() })
        let socket = FakeSocket(capabilities: ["core"]) { _ in .result(.object([:])) }
        harness.connector.script(.socket(socket))
        await harness.client.start()
        await until("connected") { await harness.client.currentState == .connected(nameEndpoint) }
        await #expect(throws: TransportError.proofFailed) {
            _ = try await harness.client.request(
                SessionsStopParams(clientId: MobileID.make(), project: "p", conversation: "c"))
        }
        await harness.client.stop()
    }
}
