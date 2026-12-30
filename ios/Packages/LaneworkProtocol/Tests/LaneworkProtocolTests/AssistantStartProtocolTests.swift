import Foundation
import Testing

@testable import LaneworkProtocol

@Suite("assistant.start")
struct AssistantStartProtocolTests {
    @Test func assistantStart() throws {
        let params: AssistantStartParams = try Fixture.decode("AssistantStartParams")
        #expect(params.project == "lanework-public")
        let created: AssistantStartResult = try Fixture.decode("AssistantStartResult.created")
        let existing: AssistantStartResult = try Fixture.decode("AssistantStartResult.existing")
        #expect(created.created && !existing.created)
        #expect(created.conversation == existing.conversation)
        #expect(MobileMethod.assistantStart.wire == "assistant.start")
        #expect(MobileMethod.assistantStart.scope == .assistantChat)
        #expect(MobileMethod.assistantStart.capability == Capability.assistantStart)
        #expect(MobileMethod.assistantStart.requiresProof)
        #expect(MobileMethod.known.contains(.assistantStart))
        let request: MobileEnvelope = try Fixture.decode("MobileEnvelope.request.assistant-start")
        guard case .request(let frame) = request else {
            Issue.record("not a request")
            return
        }
        #expect(frame.method == "assistant.start")
        #expect(frame.proof != nil)
        let errors = ["gone", "forbidden-scope", "unsupported"].map { "assistant-start-\($0)" }
        for name in errors {
            let envelope: MobileEnvelope = try Fixture.decode("MobileEnvelope.error.\(name)")
            guard case .response(let response) = envelope, case .failure = response.outcome else {
                Issue.record("\(name) is not an error response")
                continue
            }
        }
    }

    /// The contracts' invalid fixtures: a checker there rejects each. Swift's `Codable` ignores unknown
    /// keys, so `extra-text` still decodes here (the Mac, not the phone, enforces strict params); a
    /// missing or mistyped member must fail.
    @Test(arguments: [
        "AssistantStartParams.no-client-id", "AssistantStartResult.created-string",
        "AssistantStartResult.no-created",
    ])
    func assistantStartInvalid(name: String) throws {
        let data = try Fixture.data(name, folder: "Fixtures/invalid")
        if name.hasPrefix("AssistantStartParams") {
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(AssistantStartParams.self, from: data)
            }
        } else {
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(AssistantStartResult.self, from: data)
            }
        }
    }

    @Test func assistantStartIgnoresUnknownMembers() throws {
        let data = try Fixture.data("AssistantStartParams.extra-text", folder: "Fixtures/invalid")
        let params = try JSONDecoder().decode(AssistantStartParams.self, from: data)
        #expect(params.project == "lanework-public")
    }
}
