import Foundation
import LaneworkProtocol
import LaneworkTransport
import Testing

@testable import LaneworkFeatures

@MainActor
@Suite("Assistant: / commands", .timeLimit(.minutes(3)))
struct AssistantCommandsTests {
    @MainActor private struct Rig {
        let backend = FakeAssistantBackend()
        let sessions = FakeSessionsBackend()
        let cache = FakeSessionsCache()
        let model: AssistantModel

        init(commands: Set<String> = [Capability.assistantClear, Capability.assistantWrapup]) {
            backend.setCommands(commands)
            backend.script(
                project: "p1", result: .success(decoded(AssistantOpenResult.self, #"{"conversation":"a1"}"#)))
            sessions.setProjects([ProjectItem(id: "p1", name: "Lanework")], pages: [:])
            model = AssistantModel(
                desktopId: "d1", backend: backend, sessionsBackend: sessions, cache: cache,
                now: { fixedNow })
        }

        /// Connects and waits until the Assistant and its commands are ready.
        func ready() async -> Task<Void, Never> {
            let task = Task { await model.run() }
            sessions.emit(connectedState)
            await until("assistant ready") { model.phase == .ready }
            await until("commands read") { !model.commands.available.isEmpty }
            return task
        }
    }

    private func cleared(_ new: String = "a2") -> AssistantClearResult {
        decoded(AssistantClearResult.self, #"{"conversation":"\#(new)","previous":"a1"}"#)
    }

    private func done(_ new: String = "a2") -> AssistantWrapupResult {
        .done(conversation: new, previous: "a1", summary: "Shipped FE-09.")
    }

    private func body(_ code: ErrorCode, _ message: String = "Desktop words") -> ErrorBody {
        ErrorBody(code: code, message: message, retryable: code != .gone)
    }

    // MARK: The list

    @Test func theListFiltersAndNeedsTheCapability() {
        let both: [AssistantSlashCommand] = [.clear, .wrapup]
        #expect(AssistantSlashCommand.matching("/", among: both) == both)
        #expect(AssistantSlashCommand.matching("/w", among: both) == [.wrapup])
        #expect(AssistantSlashCommand.matching("/wrap u", among: both) == [.wrapup])
        #expect(AssistantSlashCommand.matching("/x", among: both).isEmpty)
        #expect(AssistantSlashCommand.matching("hello", among: both).isEmpty)
        #expect(AssistantSlashCommand.matching("/", among: [.clear]) == [.clear])
        #expect(AssistantSlashCommand.exact("/clear", among: []) == nil, "plain text when the Mac cannot")
        #expect(AssistantSlashCommand.exact(" /Wrap up ", among: both) == .wrapup)
    }

    @Test func onlyNamedCommandsAreListed() async {
        let rig = Rig(commands: [Capability.assistantClear])
        let task = await rig.ready()
        defer { task.cancel() }
        #expect(rig.model.commands.available == [.clear])
    }

    // MARK: Clear

    @Test func clearAsksFirstAndNothingIsSentUntilConfirmed() async {
        let rig = Rig()
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.clear)

        #expect(rig.model.commands.confirmingClear)
        #expect(!rig.model.commands.confirmingWrapup)
        #expect(rig.backend.clearClientIds.isEmpty)
        #expect(rig.model.transcript?.conversation == "a1")
    }

    @Test func cancelledClearSendsNothing() async {
        let rig = Rig()
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.clear)
        // What the dialog's Cancel (or a tap outside it) does to the binding.
        rig.model.commands.confirmingClear = false

        #expect(!rig.model.commands.confirmingClear)
        #expect(rig.backend.clearClientIds.isEmpty)
        #expect(rig.model.transcript?.conversation == "a1")
    }

    @Test func confirmedClearSendsOnceAndSwitchesToTheNewConversation() async {
        let rig = Rig()
        rig.backend.scriptClear(.success(cleared()))
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.clear)
        await rig.model.commands.confirmClear()

        #expect(rig.model.transcript?.conversation == "a2")
        #expect(rig.model.transcript?.state.turns.isEmpty == true)
        #expect(!rig.model.commands.confirmingClear)
        #expect(!rig.model.commands.confirmingWrapup)
        #expect(rig.model.commands.activity == .idle)
        #expect(rig.backend.clearClientIds.count == 1)
    }

    @Test func aFailedClearKeepsItsKeyAndRetryReplaysIt() async {
        let rig = Rig()
        rig.backend.scriptClear(.failure(TransportError.timeout))
        rig.backend.scriptClear(.success(cleared()))
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.clear)
        await rig.model.commands.confirmClear()
        #expect(rig.model.commands.notice != nil)
        #expect(rig.model.commands.retryable == .clear)
        await rig.model.commands.retry()

        #expect(Set(rig.backend.clearClientIds).count == 1, "the Mac replays the same key")
        #expect(rig.model.transcript?.conversation == "a2")
    }

    // MARK: Messages

    @Test(arguments: [
        (ErrorCode.busy, "Assistant is still answering. Try again when it finishes."),
        (ErrorCode.rateLimited, "You can clear or wrap up 3 times an hour. Try again later."),
        (ErrorCode.internal, "Desktop words"),
        (ErrorCode.unknown("odd"), "Could not do that. Try again."),
    ])
    func errorsHaveTheirOwnWords(code: ErrorCode, text: String) async {
        let rig = Rig()
        rig.backend.scriptClear(.failure(body(code)))
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.clear)
        await rig.model.commands.confirmClear()

        #expect(rig.model.commands.notice == text)
        #expect(rig.model.transcript?.conversation == "a1", "the old conversation stays")
        #expect((rig.model.commands.retryable != nil) == (code == .internal || code == .unknown("odd")))
    }

    @Test func whileTheAssistantAnswersNothingIsSent() async {
        let rig = Rig()
        let task = await rig.ready()
        defer { task.cancel() }
        rig.model.transcript?.state.apply(
            snapshot: decoded(WireSnapshot.self, snapshotJSON(epoch: "e1", seq: 1, engine: "running")))

        await rig.model.commands.choose(.clear)
        await rig.model.commands.choose(.wrapup)

        #expect(rig.model.commands.notice == AssistantCommandMessage.answering)
        #expect(rig.backend.clearClientIds.isEmpty && rig.backend.wrapClientIds.isEmpty)
        #expect(!rig.model.commands.confirmingWrapup)
    }

    // MARK: Wrap up

    @Test func wrapupAsksFirstAndNothingIsSentUntilConfirmed() async {
        let rig = Rig()
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.choose(.wrapup)

        #expect(rig.model.commands.confirmingWrapup)
        #expect(rig.backend.wrapClientIds.isEmpty)
    }

    @Test func wrapupRunsThenTheEventFinishesIt() async {
        let rig = Rig()
        rig.backend.scriptWrap(.success(.running))
        let task = await rig.ready()
        defer { task.cancel() }
        let listener = Task { await rig.model.commands.listen() }
        defer { listener.cancel() }
        await until("listening") { rig.backend.isListeningForWrapped }

        await rig.model.commands.confirmWrapup()
        #expect(rig.model.commands.activity == .wrappingUp)
        #expect(rig.model.transcript?.isReadOnly == true, "the old chat takes nothing while it wraps up")

        let key = rig.backend.wrapClientIds[0]
        rig.backend.emitWrapped(
            decoded(
                AssistantWrappedEvent.self,
                #"{"clientId":"\#(key)","conversation":"a2","previous":"a1","summary":"Shipped FE-09."}"#))
        await until("switched") { rig.model.transcript?.conversation == "a2" }

        #expect(rig.model.commands.handoff == "Shipped FE-09.")
        #expect(rig.model.commands.activity == .idle)
        #expect(rig.model.transcript?.isReadOnly == false)
    }

    @Test func comingBackReplaysTheSameKeyAndShowsTheResult() async {
        let rig = Rig()
        rig.backend.scriptWrap(.success(.running))
        rig.backend.scriptWrap(.success(done()))
        let task = await rig.ready()
        defer { task.cancel() }

        await rig.model.commands.confirmWrapup()
        await rig.model.refresh()  // the reconnect, or the return to the screen

        #expect(rig.backend.wrapClientIds.count == 2)
        #expect(Set(rig.backend.wrapClientIds).count == 1)
        #expect(rig.model.transcript?.conversation == "a2")
        #expect(rig.model.commands.handoff == "Shipped FE-09.")
    }

    @Test func aWrapupThatWroteNoHandoffKeepsTheOldConversation() async {
        let rig = Rig()
        rig.backend.scriptWrap(.success(.running))
        let task = await rig.ready()
        defer { task.cancel() }
        let listener = Task { await rig.model.commands.listen() }
        defer { listener.cancel() }
        await until("listening") { rig.backend.isListeningForWrapped }

        await rig.model.commands.confirmWrapup()
        let key = rig.backend.wrapClientIds[0]
        rig.backend.emitWrapped(
            decoded(
                AssistantWrappedEvent.self,
                #"{"clientId":"\#(key)","error":{"code":"internal","#
                    + #""message":"No handoff.","retryable":true}}"#))
        await until("failed") { rig.model.commands.notice != nil }

        #expect(rig.model.commands.notice == "No handoff.")
        #expect(rig.model.transcript?.conversation == "a1")
        #expect(rig.model.transcript?.isReadOnly == false)
    }

    @Test func offlineNothingIsSentOrQueued() async {
        let rig = Rig()
        let task = await rig.ready()
        defer { task.cancel() }
        rig.sessions.emit(.waiting(attempt: 1, delay: .seconds(1)))
        await until("offline") { !rig.model.isLive }

        await rig.model.commands.choose(.clear)

        #expect(rig.model.commands.notice != nil)
        #expect(rig.backend.clearClientIds.isEmpty)
        #expect(rig.sessions.enqueued.isEmpty, "a command never goes through the outbox")
    }
}
