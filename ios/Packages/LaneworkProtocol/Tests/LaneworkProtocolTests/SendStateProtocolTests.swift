import Foundation
import Testing

@testable import LaneworkProtocol

@Suite("send_state")
struct SendStateProtocolTests {
    @Test func theHeldAnswerCarriesASendId() throws {
        let held: SessionsSendResult = try Fixture.decode("SessionsSendResult.held")
        #expect(held.held && held.sendId == "Zk3vQ8sT1nYb6LwPc0RxUg")
        let plain: SessionsSendResult = try Fixture.decode("SessionsSendResult")
        #expect(!plain.held && plain.sendId == nil, "an older desktop names no sendId")
    }

    @Test(arguments: [
        ("SendStateEvent", SendState.sent), ("SendStateEvent.denied", .denied),
        ("SendStateEvent.expired", .expired), ("SendStateEvent.failed", .failed),
    ])
    func everyState(name: String, state: SendState) throws {
        let event: SendStateEvent = try Fixture.decode(name)
        #expect(event.state == state)
        #expect(event.sendId == "Zk3vQ8sT1nYb6LwPc0RxUg")
    }

    @Test func theEventDecodesFromItsFrame() throws {
        let envelope: MobileEnvelope = try Fixture.decode("MobileEnvelope.event.send-state")
        guard case .event(let frame) = envelope, case .sendState(let event) = try MobileEvent(frame) else {
            Issue.record("not a send_state event")
            return
        }
        #expect(event.state == .expired)
        #expect(frame.sub == nil && frame.seq == nil, "on no subscription")
    }

    @Test func theCapabilityIsNamedInHello() {
        #expect(Capability.phone.contains("sessions.send_state"))
        #expect(Capability.sessionsSendState == "sessions.send_state")
    }

    @Test func aStateWeDoNotKnowDoesNotBreakDecoding() throws {
        let json = #"{"sendId":"a","project":"p","conversation":"c","state":"later"}"#
        let event = try JSONDecoder().decode(SendStateEvent.self, from: Data(json.utf8))
        #expect(event.state == .unknown("later"))
    }
}
