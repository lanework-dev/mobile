import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// The Assistant's "/" commands: `/clear` and `/wrap up`. Both are signed commands on a live socket,
/// never the outbox. The `clientId` of an unfinished command is kept until a final answer, so a
/// retry, a reconnect or a return to the screen replays it instead of doing it twice.
@MainActor
@Observable
public final class AssistantCommands {
    public enum Activity: Equatable {
        case idle
        case clearing
        /// The Assistant is writing the handoff: `running` came back, the end is still to come.
        case wrappingUp
    }

    /// What the owning model lends: which project, whether the socket is up and whether the
    /// Assistant is answering, and how to show a new conversation.
    struct Context {
        var project: @MainActor () -> String?
        var isLive: @MainActor () -> Bool
        var isAnswering: @MainActor () -> Bool
        var show: @MainActor (_ project: String, _ conversation: String) async -> Void
        var freeze: @MainActor (Bool) -> Void
    }

    /// The commands the desktop named in `hello`.
    private(set) var available: [AssistantSlashCommand] = []
    public private(set) var activity: Activity = .idle
    /// The last thing that went wrong, in plain words.
    public private(set) var notice: String?
    /// The failed command can be tried again.
    private(set) var retryable: AssistantSlashCommand?
    /// The handoff of the last wrap-up, shown above the new conversation until dismissed.
    public private(set) var handoff: String?
    /// The confirm dialog for `/clear` is up. Nothing is sent until `confirmClear()`.
    public var confirmingClear = false
    /// The confirm dialog for `/wrap up` is up. Nothing is sent until `confirmWrapup()`.
    public var confirmingWrapup = false

    private let backend: any AssistantBackend
    private let now: @Sendable () -> Date
    private var context: Context?
    private var pending: [AssistantSlashCommand: Pending] = [:]

    private struct Pending {
        let clientId: String
        let project: String
        let since: Date
    }

    /// The Mac keeps the answer to a `clientId` for ten minutes (contracts).
    private static let window: TimeInterval = 600

    init(backend: any AssistantBackend, now: @escaping @Sendable () -> Date = { Date() }) {
        self.backend = backend
        self.now = now
    }

    func attach(_ context: Context) { self.context = context }

    public var isBusy: Bool { activity != .idle }
    public var isWrappingUp: Bool { activity == .wrappingUp }

    /// Re-reads which commands exist, then replays an unfinished wrap-up.
    func refresh() async {
        var found: [AssistantSlashCommand] = []
        for command in AssistantSlashCommand.allCases {
            let named = await backend.supportsAssistantCommand(command.capability)
            if named { found.append(command) }
        }
        available = found
        await resume()
    }

    func dismissHandoff() { handoff = nil }
    func dismissNotice() {
        notice = nil
        retryable = nil
    }

    /// A command was chosen in the list, or typed in full and sent.
    func choose(_ command: AssistantSlashCommand) async {
        guard available.contains(command), !isBusy else { return }
        notice = nil
        retryable = nil
        guard context?.isLive() == true else {
            notice = SessionsMessage.text(for: TransportError.notConnected)
            return
        }
        guard context?.isAnswering() != true else {
            notice = AssistantCommandMessage.answering
            return
        }
        switch command {
        case .clear: confirmingClear = true
        case .wrapup: confirmingWrapup = true
        }
    }

    /// The clear dialog's button.
    func confirmClear() async {
        confirmingClear = false
        guard !isBusy else { return }
        await clear()
    }

    /// The wrap-up dialog's button.
    func confirmWrapup() async {
        confirmingWrapup = false
        guard !isBusy else { return }
        await wrapUp()
    }

    func retry() async {
        guard let command = retryable else { return }
        retryable = nil
        notice = nil
        switch command {
        case .clear: await clear()
        case .wrapup: await wrapUp()
        }
    }

    // MARK: Clear

    private func clear() async {
        guard let project = context?.project() else { return }
        let clientId = key(for: .clear, project: project)
        activity = .clearing
        context?.freeze(true)
        do {
            let result = try await backend.assistantClear(clientId: clientId, project: project)
            pending[.clear] = nil
            handoff = nil
            activity = .idle
            context?.freeze(false)
            await context?.show(project, result.conversation)
        } catch {
            fail(error, command: .clear)
        }
    }

    // MARK: Wrap up

    private func wrapUp() async {
        guard let project = context?.project() else { return }
        let clientId = key(for: .wrapup, project: project)
        activity = .wrappingUp
        context?.freeze(true)
        await sendWrapup(clientId: clientId, project: project)
    }

    private func sendWrapup(clientId: String, project: String) async {
        do {
            switch try await backend.assistantWrapup(clientId: clientId, project: project) {
            case .running: break
            case .done(let conversation, _, let summary):
                await finishWrapup(project: project, conversation: conversation, summary: summary)
            }
        } catch {
            fail(error, command: .wrapup)
        }
    }

    /// Replays an unfinished wrap-up with its own key: the answer is `running` or `done`.
    func resume() async {
        guard let wrap = pending[.wrapup], now().timeIntervalSince(wrap.since) < Self.window,
            context?.isLive() == true, context?.project() == wrap.project
        else { return }
        activity = .wrappingUp
        context?.freeze(true)
        await sendWrapup(clientId: wrap.clientId, project: wrap.project)
    }

    /// Listens for `assistant_wrapped`, which ends a wrap-up the phone is waiting on.
    func listen() async {
        for await event in await backend.assistantWrappedEvents() {
            guard let wrap = pending[.wrapup], wrap.clientId == event.clientId else { continue }
            if let conversation = event.conversation, let summary = event.summary {
                await finishWrapup(project: wrap.project, conversation: conversation, summary: summary)
            } else if let error = event.error {
                fail(error, command: .wrapup)
            }
        }
    }

    private func finishWrapup(project: String, conversation: String, summary: String) async {
        pending[.wrapup] = nil
        activity = .idle
        notice = nil
        retryable = nil
        context?.freeze(false)
        await context?.show(project, conversation)
        // After the switch, so showing the new conversation does not drop it.
        handoff = summary
    }

    // MARK: Shared

    private func key(for command: AssistantSlashCommand, project: String) -> String {
        if let kept = pending[command], kept.project == project,
            now().timeIntervalSince(kept.since) < Self.window {
            return kept.clientId
        }
        let clientId = MobileID.make()
        pending[command] = Pending(clientId: clientId, project: project, since: now())
        return clientId
    }

    /// A transport failure keeps the key (the Mac may have done it, and a retry replays the answer);
    /// an answer from the Mac is final and ends the key.
    private func fail(_ error: any Error, command: AssistantSlashCommand) {
        if error is ErrorBody { pending[command] = nil }
        activity = .idle
        context?.freeze(false)
        notice = AssistantCommandMessage.text(for: error)
        retryable = AssistantCommandMessage.canRetry(error) ? command : nil
    }
}
