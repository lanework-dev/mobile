import Foundation
import Testing

@testable import LaneworkProtocol

@Suite("Golden fixtures") struct FixtureTests {
    @Test func requestEnvelope() throws {
        let frame: MobileEnvelope = try Fixture.decode("MobileEnvelope.request")
        guard case .request(let request) = frame else {
            Issue.record("not a request")
            return
        }
        #expect(request.id == "req-1")
        #expect(MobileMethod(wire: request.method) == .sessionsSend)
        #expect(request.proof != nil)
        let params: SessionsSendParams = try request.params.decoded()
        #expect(params.text == "Go on.")
        #expect(params.clientId == "6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F")
    }

    @Test func deviceRevokeRequestEnvelope() throws {
        let frame: MobileEnvelope = try Fixture.decode("MobileEnvelope.request.device-revoke")
        guard case .request(let request) = frame else {
            Issue.record("not a request")
            return
        }
        #expect(request.id == "req-9")
        #expect(MobileMethod(wire: request.method) == .deviceRevoke)
        #expect(request.proof != nil)
        let params: DeviceRevokeParams = try request.params.decoded()
        #expect(params.clientId == "6F1C2B7E-3D4A-4E5B-9C8D-1A2B3C4D5E6F")
        // The params hold the idempotency key and nothing else.
        guard case .object(let fields) = request.params else {
            Issue.record("not an object")
            return
        }
        #expect(Set(fields.keys) == ["clientId"])
        // What the phone builds has the same shape.
        let built = try RequestFrame(id: "req-9", command: params, proof: "a.b.c")
        #expect(built.method == "device.revoke")
        #expect(built.params == request.params)
    }

    @Test func responseEnvelope() throws {
        let frame: MobileEnvelope = try Fixture.decode("MobileEnvelope.response")
        guard case .response(let response) = frame else {
            Issue.record("not a response")
            return
        }
        let result = try response.result(for: SessionsSendParams.self)
        #expect(result.engine.state == .running)
        #expect(!result.held)
    }

    @Test func errorEnvelope() throws {
        let frame: MobileEnvelope = try Fixture.decode("MobileEnvelope.error")
        guard case .response(let response) = frame else {
            Issue.record("not a response")
            return
        }
        guard case .failure(let error) = response.outcome else {
            Issue.record("not an error")
            return
        }
        #expect(error.code == .gone)
        #expect(!error.retryable)
    }

    @Test func eventEnvelope() throws {
        let frame: MobileEnvelope = try Fixture.decode("MobileEnvelope.event")
        guard case .event(let event) = frame else {
            Issue.record("not an event")
            return
        }
        #expect(event.seq == 19)
        let typed = try MobileEvent(event)
        #expect(typed == .transcript(.delta(" Reading the spec"), sub: "sub-1", seq: 19))
    }

    @Test func helloAndResult() throws {
        let hello: Hello = try Fixture.decode("Hello")
        #expect(hello.protocol == 1)
        #expect(Capability.hasCapability(Capability.boardRead, in: hello.capabilities))
        let result: HelloResult = try Fixture.decode("HelloResult")
        #expect(result.epoch == "k3Jx9pQ2mVw")
        #expect(result.supports(Capability.core))
        #expect(!result.supports(Capability.boardRead))
        #expect(result.device.scopes.count == 5)
        #expect(result.device.scopes.first == .sessionsRead)
        #expect(result.limits.boardCards == 50)
    }

    @Test func sessionsAndProjects() throws {
        let item: SessionItem = try Fixture.decode("SessionItem")
        #expect(item.id == item.conversation)
        let list: SessionsListResult = try Fixture.decode("SessionsListResult")
        #expect(!list.items.isEmpty)
        let projects: ProjectsListResult = try Fixture.decode("ProjectsListResult")
        #expect(!projects.projects.isEmpty)
        let engine: EngineStateView = try Fixture.decode("EngineStateView")
        #expect(engine.queued >= 0)
    }

    @Test func subscribeSnapshot() throws {
        let result: SessionsSubscribeResult = try Fixture.decode("SessionsSubscribeResult.snapshot")
        guard case .snapshot(let snapshot) = result.payload else {
            Issue.record("no snapshot")
            return
        }
        #expect(snapshot.turns.count == 2)
        #expect(snapshot.turns[1].tools.map(\.tool) == ["Bash", "Read"])
        #expect(snapshot.windowStart == 40)
        #expect(snapshot.cards.first?.requestId == "toolu_01A")
        #expect(snapshot.cards.first?.questions == nil)
    }

    @Test func subscribeEvents() throws {
        let result: SessionsSubscribeResult = try Fixture.decode("SessionsSubscribeResult.events")
        guard case .events(let events) = result.payload else {
            Issue.record("no events")
            return
        }
        #expect(events == [SequencedEvent(seq: 19, event: .delta(" Reading the spec"))])
    }

    @Test func transcriptEvents() throws {
        let turn: TranscriptEvent = try Fixture.decode("TranscriptEvent.turn")
        guard case .turn(let view) = turn else {
            Issue.record("not a turn")
            return
        }
        #expect(view.role == .assistant)
        #expect(try Fixture.decode(TranscriptEvent.self, "TranscriptEvent.moved") == .moved)
        let state: TranscriptEvent = try Fixture.decode("TranscriptEvent.state")
        #expect(state == .state(EngineStateView(state: .idle, queued: 1, paused: true)))
    }

    @Test func permissionCards() throws {
        let git: PermissionCardView = try Fixture.decode("PermissionCardView.git")
        #expect(git.gitAdd?.first?.files.map(\.state) == [.new, .modified])
        let question: PermissionCardView = try Fixture.decode("PermissionCardView.question")
        #expect(question.questions?.isEmpty == false)
        let managed: PermissionCardView = try Fixture.decode("PermissionCardView.managed")
        #expect(managed.managed)
    }

    @Test func permissionAnswerEncodesOnlyAllowedFields() throws {
        let request: PermissionAnswerRequest = try Fixture.decode("PermissionAnswerRequest.answers")
        #expect(request.decision == .allowOnce)
        #expect(request.answers?["Which package manager should I use?"] == "bun")
        let json = try JSONValue(encoding: request)
        guard case .object(let fields) = json else {
            Issue.record("not an object")
            return
        }
        #expect(
            Set(fields.keys) == ["clientId", "project", "conversation", "requestId", "decision", "answers"])
        let deny: PermissionAnswerRequest = try Fixture.decode("PermissionAnswerRequest.deny")
        #expect(deny.decision == .deny)
    }

    @Test func needs() throws {
        let permission: NeedsItem = try Fixture.decode("NeedsItem.permission")
        guard case .permission(let card) = permission else {
            Issue.record("not a permission")
            return
        }
        #expect(card.requestId == "toolu_01A")
        let waiting: NeedsItem = try Fixture.decode("NeedsItem.session_waiting")
        #expect(
            waiting
                == .sessionWaiting(
                    project: "lanework-public", conversation: "c8f2a4d0-1b3e-4c5d-8e7f-0a1b2c3d4e5f",
                    title: "Fix the failing specs", since: "2026-12-16T09:30:00.000Z"))
        let result: NeedsListResult = try Fixture.decode("NeedsListResult")
        #expect(!result.items.isEmpty)
    }

    @Test func assistant() throws {
        let message: AssistantMessage = try Fixture.decode("AssistantMessage")
        #expect(message.role == .assistant || message.role == .user)
        let opened: AssistantOpenResult = try Fixture.decode("AssistantOpenResult")
        #expect(!opened.conversation.isEmpty)
    }

    @Test func board() throws {
        let view: BoardView = try Fixture.decode("BoardView")
        #expect(view.lanes.map(\.role) == [.active, .review])
        #expect(view.cards.first?.priority == .high)
        #expect(view.cards.first?.progress == CardProgress(done: 3, total: 12))
        let detail: CardDetailView = try Fixture.decode("CardDetailView")
        #expect(detail.checklist.map(\.section) == [.decisions, .verify])
        #expect(detail.latestCheckpoint?.text == "Types written, fixtures next.")
    }

    @Test func events() throws {
        let closing: ClosingEvent = try Fixture.decode("ClosingEvent")
        #expect(closing.reason == .reauth)
        #expect(!closing.reason.isFinal)
        let needs: NeedsEvent = try Fixture.decode("NeedsEvent")
        #expect(needs.count == 2)
        let done: PermissionDoneEvent = try Fixture.decode("PermissionDoneEvent")
        #expect(!done.requestId.isEmpty)
        let endpoint: EndpointChangedEvent = try Fixture.decode("EndpointChangedEvent")
        #expect((1...65535).contains(endpoint.port))
    }

    @Test func methodResults() throws {
        let earlier: SessionsEarlierResult = try Fixture.decode("SessionsEarlierResult")
        #expect(earlier.turns.count <= 50)
        let board: BoardView = try Fixture.decode("BoardViewResult")
        #expect(!board.project.isEmpty)
        let card: CardDetailView = try Fixture.decode("BoardCardResult")
        #expect(!card.id.isEmpty)
        let ping: PingResult = try Fixture.decode("PingResult")
        #expect(!ping.serverTime.isEmpty)
        let params: SessionsSubscribeParams = try Fixture.decode("SessionsSubscribeParams")
        #expect(!params.project.isEmpty)
    }
}

@Suite("Unknown values degrade") struct UnknownTests {
    @Test func unknownEnumValues() throws {
        let item: SessionItem = try Fixture.decode(
            json: """
                {"conversation":"c","project":"p","title":"t","agent":"future-agent","model":"m",
                 "status":"hibernating","updatedAt":"2026-12-16T09:30:00.000Z","managed":false,
                 "waitingCount":0}
                """)
        #expect(item.status == .unknown("hibernating"))
        #expect(item.agent == "future-agent")
        let error: ErrorBody = try Fixture.decode(
            json: #"{"code":"teapot","message":"no","retryable":true}"#)
        #expect(error.code == .unknown("teapot"))
        #expect(ErrorCode(wire: "gone") == .gone)
    }

    @Test func unknownFieldsAreIgnored() throws {
        let engine: EngineStateView = try Fixture.decode(
            json: #"{"state":"running","queued":0,"paused":false,"future":{"a":1}}"#)
        #expect(engine.state == .running)
        let card: PermissionCardView = try Fixture.decode(
            json: """
                {"requestId":"r","project":"p","conversation":"c","tool":"Bash","preview":"ls",
                 "truncated":false,"questions":null,"askedAt":"2026-12-16T09:30:00.000Z",
                 "managed":false,"risk":"high"}
                """)
        #expect(card.gitAdd == nil)
    }

    @Test func unknownEventKindsAndFrames() throws {
        #expect(
            try Fixture.decode(TranscriptEvent.self, json: #"{"kind":"typing","who":"x"}"#)
                == .unknown(kind: "typing"))
        #expect(
            try Fixture.decode(NeedsItem.self, json: #"{"kind":"proposal","id":"x"}"#)
                == .unknown(kind: "proposal"))
        #expect(
            try Fixture.decode(MobileEnvelope.self, json: #"{"type":"batch","items":[]}"#)
                == .unknown(type: "batch"))
        let frame = EventFrame(event: "future_event", data: .object([:]))
        #expect(try MobileEvent(frame) == .unknown(name: "future_event"))
    }

    @Test func phoneNamesTheCapabilitiesOfTheEventsItNeeds() {
        // The desktop sends `transcript` only for `sessions.read`, and `permission`,
        // `permission_done` and `needs` only for `needs`. Naming only `core` loses them all.
        #expect(Capability.phone.contains(Capability.core))
        #expect(Capability.phone.contains(Capability.sessionsRead))
        #expect(Capability.phone.contains(Capability.needs))
        #expect(Capability.phone.contains(Capability.permissionsAnswer))
        #expect(Set(Capability.phone).count == Capability.phone.count)
    }

    @Test func unknownScopeAndCapability() throws {
        let scopes: [Scope] = try Fixture.decode(json: #"["sessions:read","files:read"]"#)
        #expect(scopes == [.sessionsRead, .unknown("files:read")])
        #expect(Scope.unknown("files:read").wire == "files:read")
        #expect(!Capability.hasCapability("future.thing", in: [Capability.core]))
    }

    @Test func unknownTurnRoleAndClosingReason() throws {
        let turn: TurnView = try Fixture.decode(
            json: #"{"id":"t","role":"system","text":"","truncated":false,"tools":[],"at":null}"#)
        #expect(turn.role == .unknown("system"))
        #expect(
            try Fixture.decode(ClosingEvent.self, json: #"{"reason":"maintenance"}"#).reason
                == .unknown("maintenance"))
    }
}

@Suite("Requests and cursors") struct RequestTests {
    @Test func everyCommandCarriesAClientID() throws {
        let params = SessionsSendParams(project: "p", conversation: "c", text: "hi")
        #expect(UUID(uuidString: params.clientId) != nil)
        let frame = try RequestFrame(id: "req-9", command: params, proof: "a.b.c")
        #expect(frame.method == "sessions.send")
        guard case .object(let fields) = frame.params else {
            Issue.record("not an object")
            return
        }
        #expect(fields["clientId"] == .string(params.clientId))
        #expect(fields["text"] == .string("hi"))
    }

    @Test func subscribeOmitsAfterWhenNil() throws {
        let params = SessionsSubscribeParams(project: "p", conversation: "c")
        guard case .object(let fields) = try JSONValue(encoding: params) else {
            Issue.record("not an object")
            return
        }
        #expect(fields["after"] == nil)
    }

    @Test func methodTable() {
        #expect(MobileMethod.sessionsSend.scope == .sessionsWrite)
        #expect(MobileMethod.permissionAnswer.requiresProof)
        #expect(!MobileMethod.boardView.requiresProof)
        #expect(MobileMethod.needsList.capability == Capability.needs)
        #expect(MobileMethod.deviceRevoke.wire == "device.revoke")
        #expect(MobileMethod.deviceRevoke.scope == nil)
        #expect(MobileMethod.deviceRevoke.capability == "device.revoke")
        #expect(MobileMethod.deviceRevoke.requiresProof)
        #expect(MobileMethod.known.contains(.deviceRevoke))
        #expect(MobileMethod(wire: "voice.start") == .unknown("voice.start"))
    }

    @Test func envelopeRoundTrip() throws {
        let frame = MobileEnvelope.response(
            ResponseFrame(
                id: "r", outcome: .failure(ErrorBody(code: .notReady, message: "Wait.", retryable: true))))
        let data = try JSONEncoder().encode(frame)
        #expect(try JSONDecoder().decode(MobileEnvelope.self, from: data) == frame)
    }

    @Test func cursorRules() {
        var cursor = ConversationCursor(epoch: "e1", seq: 18)
        #expect(cursor.verdict(epoch: "e1", seq: 19) == .apply)
        #expect(cursor.verdict(epoch: "e1", seq: 18) == .drop)
        #expect(cursor.verdict(epoch: "e1", seq: 21) == .gap)
        #expect(cursor.verdict(epoch: "e2", seq: 1) == .newEpoch)
        cursor.advance(to: 19)
        #expect(cursor.seq == 19)
    }

    @Test func closeCodes() {
        #expect(CloseCode(code: 4401) == .reauth)
        #expect(CloseCode(code: 4999) == .unknown("4999"))
        // MOBILE_CLOSE_CODES: reason to code.
        let expected: [(ClosingReason, Int)] = [
            (.shutdown, 1001), (.restart, 1001), (.addressChanged, 1001), (.reauth, 4401),
            (.revoked, 4403), (.killSwitch, 4403), (.replaced, 4409),
        ]
        for (reason, code) in expected {
            #expect(CloseCode(reason: reason) == CloseCode(code: code))
            #expect(CloseCode(reason: reason)?.wire == String(code))
        }
        #expect(CloseCode(reason: .unknown("maintenance")) == nil)
        #expect(CloseCode.known.map(\.wire) == ["1001", "4401", "4403", "4409"])
    }
}
