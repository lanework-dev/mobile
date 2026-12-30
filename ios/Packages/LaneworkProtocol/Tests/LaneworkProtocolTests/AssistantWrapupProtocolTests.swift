import Foundation
import Testing

@testable import LaneworkProtocol

@Suite("assistant.clear and assistant.wrapup")
struct AssistantWrapupProtocolTests {
    @Test func methods() {
        for (method, wire, capability) in [
            (MobileMethod.assistantClear, "assistant.clear", Capability.assistantClear),
            (MobileMethod.assistantWrapup, "assistant.wrapup", Capability.assistantWrapup),
        ] {
            #expect(method.wire == wire)
            #expect(method.scope == .assistantChat)
            #expect(method.capability == capability)
            #expect(method.requiresProof)
            #expect(MobileMethod.known.contains(method))
        }
        #expect(Capability.phone.contains(Capability.assistantWrapup))
    }

    @Test func results() throws {
        let clear: AssistantClearResult = try Fixture.decode("AssistantClearResult")
        #expect(clear.conversation != clear.previous)
        let running: AssistantWrapupResult = try Fixture.decode("AssistantWrapupResult.running")
        #expect(running == .running)
        let done: AssistantWrapupResult = try Fixture.decode("AssistantWrapupResult.done")
        guard case .done(_, _, let summary) = done else {
            Issue.record("not done")
            return
        }
        #expect(!summary.isEmpty)
        let params: AssistantWrapupParams = try Fixture.decode("AssistantWrapupParams")
        #expect(!params.clientId.isEmpty)
    }

    @Test func wrappedEvent() throws {
        let wrapped: AssistantWrappedEvent = try Fixture.decode("AssistantWrappedEvent")
        #expect(wrapped.summary != nil && wrapped.error == nil)
        let failed: AssistantWrappedEvent = try Fixture.decode("AssistantWrappedEvent.error")
        #expect(failed.summary == nil && failed.error?.code == .invalid)
        let envelope: MobileEnvelope = try Fixture.decode("MobileEnvelope.event.assistant-wrapped")
        guard case .event(let frame) = envelope else {
            Issue.record("not an event")
            return
        }
        guard case .assistantWrapped = try MobileEvent(frame) else {
            Issue.record("not assistant_wrapped")
            return
        }
    }

    @Test func busy() throws {
        let body: ErrorBody = try Fixture.decode("ErrorBody.busy")
        #expect(body.code == .busy && body.retryable)
        #expect(ErrorCode.known.contains(.busy))
    }
}
