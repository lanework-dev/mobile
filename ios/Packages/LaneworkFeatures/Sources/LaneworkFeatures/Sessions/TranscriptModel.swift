import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// One conversation: the cached transcript at once, then the live one; send and stop.
@MainActor
@Observable
// The send, earlier and stream parts are already split out; what is left is one state machine.
public final class TranscriptModel {  // swiftlint:disable:this type_body_length
    public let row: SessionRow
    /// The transcript. Reading it makes a view depend on it; a streamed token does not notify (see
    /// `applyLive`), so a token redraws only the bubble that reads `stream`.
    public internal(set) var state: TranscriptState {
        get {
            access(keyPath: \.state)
            return storedState
        }
        set { withMutation(keyPath: \.state) { storedState = newValue } }
    }

    @ObservationIgnored var storedState = TranscriptState()
    /// The text of the turn that is streaming, read by its bubble alone.
    @ObservationIgnored let stream = StreamBuffer()
    /// When the transcript was last confirmed live. Nil if never.
    public private(set) var confirmedAt: Date?
    /// The subscription is up and applied. False offline: the transcript is a saved copy.
    public private(set) var isLive = false
    public internal(set) var outgoing: [OutgoingMessage] = []
    /// Older turns are being read from the Mac.
    public internal(set) var isLoadingEarlier = false
    /// The last thing that went wrong or was cancelled, in plain words.
    public internal(set) var notice: String?
    /// The text of `notice` when a failed call set it (a subscribe, a page of earlier turns, a stop).
    /// The next success of that kind clears it, and only it: a notice of another kind, such as why a
    /// message was given back, stays until the reader acts.
    var failureNotice: String?
    public internal(set) var isSending = false
    public internal(set) var isStopping = false
    /// A clear or wrap-up is under way: the conversation takes no send or stop until it ends.
    public var isFrozen = false
    /// Nothing can be sent: a conductor or terminal runs it, or the phone froze it.
    public var isReadOnly: Bool { row.isReadOnly || isFrozen }
    /// Show the tasks and the Lanework context of every message. Kept here so the chat and its
    /// details screen, two routes, read and set the same switch.
    public var showsAllTasks = false
    public var showsAllContext = false
    public var draft = "" {
        didSet { if draft != oldValue, !restoringDraft { saveDraft() } }
    }

    private let desktopId: String
    let backend: any SessionsBackend
    private let cache: any SessionsCaching
    let now: @Sendable () -> Date
    private var subscription: String?
    private var buffering = false
    private var buffered: [TranscriptUpdate] = []
    private var restoringDraft = false
    var stopClientId: String?
    /// Held prompts whose text already went back to the draft: a repeated event gives it back once.
    var returnedSends: Set<String> = []
    /// Cache writes run in order, one after the other.
    private var writes: Task<Void, Never>?
    /// Counts subscribe calls: a reply that comes back after a newer call started is stale.
    private var subscribeGeneration = 0
    private var isRunning = false

    public init(
        row: SessionRow, desktopId: String, backend: any SessionsBackend, cache: any SessionsCaching,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.row = row
        self.desktopId = desktopId
        self.backend = backend
        self.cache = cache
        self.now = now
    }

    var conversation: String { row.item.conversation }
    var project: String { row.item.project }

    public var freshnessLabel: String? { FreshnessLabel.text(live: isLive, asOf: confirmedAt, now: now()) }

    public var canSend: Bool {
        !isReadOnly && !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The engine's last known state says running, but the link is down: the Mac may have finished
    /// since. The typing bubble must not spin on a copy that cannot change.
    public var isRunStatusUnknown: Bool { state.isRunning && !isLive }

    public var canStop: Bool { !isReadOnly && isLive && state.isRunning && !isStopping }

    // MARK: Running

    /// Shows the cache, then follows the Mac while the screen is open. Ends when cancelled.
    public func run() async {
        await loadCache()
        isRunning = true
        defer { isRunning = false }
        // The streams exist before the first subscribe, so no event is missed.
        let updates = await backend.transcriptUpdates()
        let notices = await backend.notices()
        let states = await backend.states()
        async let following: Void = follow(updates)
        async let noticing: Void = follow(notices)
        async let connecting: Void = follow(states)
        _ = await (following, noticing, connecting)
        isLive = false
        if let subscription {
            let backend = backend
            Task { await backend.unsubscribe(subscription: subscription) }
        }
        subscription = nil
    }

    private func follow(_ updates: AsyncStream<TranscriptUpdate>) async {
        for await update in updates { await handle(update) }
    }

    private func follow(_ notices: AsyncStream<TransportNotice>) async {
        for await notice in notices { await handle(notice) }
    }

    private func follow(_ states: AsyncStream<ConnectionState>) async {
        for await connection in states { await handle(connection) }
    }

    /// Waits until the cache writes queued so far are done. For tests and for leaving the screen.
    public func settle() async { await writes?.value }

    private func loadCache() async {
        let cached = try? await cache.transcript(desktopId: desktopId, conversation: conversation)
        if let cached, state.cursor == nil {
            state = cached.state
            confirmedAt = cached.confirmedAt
        }
        let saved = try? await cache.draft(desktopId: desktopId, conversation: conversation)
        if draft.isEmpty, let saved {
            restoringDraft = true
            draft = saved
            restoringDraft = false
        }
        let queuedSends = await backend.queuedSends(conversation: conversation)
        for queued in queuedSends where !outgoing.contains(where: { $0.clientId == queued.clientId }) {
            outgoing.append(
                OutgoingMessage(
                    clientId: queued.clientId, text: queued.text, phase: .queued, knownTurns: knownUserTurns()
                ))
        }
        await restoreSettled()
        await syncHeld()
        reconcileOutgoing()
    }

    func knownUserTurns() -> Set<String>? { OutgoingMessage.userTurns(in: state) }

    func reconcileOutgoing() {
        let before = Set(outgoing.map(\.clientId))
        outgoing = OutgoingMessage.reconciled(outgoing, with: state)
        // A message that became a turn needs no settled record any more.
        forgetSettled(before.subtracting(outgoing.map(\.clientId)))
    }

    /// A snapshot is the first sight of the transcript for a message sent without a copy.
    private func settleBaselines() {
        outgoing = OutgoingMessage.settled(outgoing, with: state)
    }

    // MARK: Following the Mac

    private func handle(_ connection: ConnectionState) async {
        if case .connected = connection {
            await subscribe(fromCursor: true)
        } else {
            isLive = false
            subscription = nil
        }
    }

    private func handle(_ notice: TransportNotice) async {
        switch notice {
        case .snapshotRequired:
            if isLive || subscription != nil { await subscribe(fromCursor: false) }
        case .outboxDelivered(let clientId, let held):
            if let index = outgoing.firstIndex(where: { $0.clientId == clientId && $0.phase == .queued }) {
                outgoing[index].phase = held ? .held : .sent
            }
            if held { await syncHeld() }
        case .sendEnded:
            await syncHeld()
        case .outboxRejected(let clientId, let code):
            guard let index = outgoing.firstIndex(where: { $0.clientId == clientId }) else { return }
            outgoing[index].phase = .failed(Self.refusalText(code: code))
        case .endpointChanged:
            break
        }
    }

    private func handle(_ update: TranscriptUpdate) async {
        if buffering {
            buffered.append(update)
        } else {
            await process(update)
        }
    }

    private func process(_ update: TranscriptUpdate) async {
        guard update.sub == subscription, let cursor = state.cursor else { return }
        switch state.verdict(epoch: cursor.epoch, seq: update.seq) {
        case .apply:
            applyLive(AppliedEvent(seq: update.seq, event: update.event), epoch: cursor.epoch)
            if state.needsReload { await subscribe(fromCursor: false) }
        case .drop:
            break
        case .gap:
            await subscribe(fromCursor: true)
        case .newEpoch:
            await subscribe(fromCursor: false)
        }
    }

    private func applyLive(_ sequenced: AppliedEvent, epoch: String) {
        if case .delta = sequenced.event, let last = storedState.turns.last, last.role == .assistant {
            applyStreamed(sequenced, last: last.id)
        } else {
            stream.reset()
            state.apply(event: sequenced.event)
            state.advance(to: sequenced.seq)
            reconcileOutgoing()
        }
        let stamp = now()
        confirmedAt = stamp
        enqueueWrite { [cache, desktopId, conversation] in
            try? await cache.appendEvents(
                desktopId: desktopId, conversation: conversation, epoch: epoch, events: [sequenced], at: stamp
            )
        }
    }

    /// Subscribes, with the cursor when there is one. A reply that cannot be read, or that does not
    /// continue from the cursor, is followed by a subscribe without `after`, which answers a snapshot.
    private func subscribe(fromCursor: Bool) async {
        buffering = true
        subscribeGeneration += 1
        let generation = subscribeGeneration
        var useCursor = fromCursor && !state.needsReload && state.cursor != nil
        for _ in 0..<2 {
            let after = useCursor ? state.cursor?.seq : nil
            do {
                let result = try await backend.subscribe(
                    project: project, conversation: conversation, after: after)
                // A newer subscribe started, or the screen closed, while this one was in flight:
                // its subscription would be left open with nobody to read it.
                if generation != subscribeGeneration || !isRunning {
                    if result.subscription != subscription {
                        await backend.unsubscribe(subscription: result.subscription)
                    }
                    return
                }
                if let previous = subscription, previous != result.subscription {
                    await backend.unsubscribe(subscription: previous)
                }
                subscription = result.subscription
                if apply(result) { break }
                useCursor = false
            } catch is DecodingError where after != nil {
                useCursor = false
            } catch {
                guard generation == subscribeGeneration else { return }
                isLive = false
                setFailureNotice(error)
                break
            }
        }
        guard generation == subscribeGeneration else { return }
        buffering = false
        let waiting = buffered
        buffered = []
        for update in waiting { await process(update) }
    }

    /// Applies a subscribe result. Returns false when the events do not continue from the cursor.
    private func apply(_ result: SubscribeReply) -> Bool {
        let stamp = now()
        switch result.payload {
        case .snapshot(let snapshot):
            stream.reset()
            state.apply(snapshot: snapshot)
            settleBaselines()
            reconcileOutgoing()
            enqueueWrite { [cache, desktopId, conversation] in
                try? await cache.storeSnapshot(
                    desktopId: desktopId, conversation: conversation, snapshot: snapshot, at: stamp)
            }
        case .events(let events):
            var applied: [AppliedEvent] = []
            for sequenced in events.sorted(by: { $0.seq < $1.seq }) {
                switch state.verdict(epoch: result.epoch, seq: sequenced.seq) {
                case .apply:
                    state.apply(event: sequenced.event)
                    state.advance(to: sequenced.seq)
                    applied.append(AppliedEvent(seq: sequenced.seq, event: sequenced.event))
                case .drop: continue
                case .gap, .newEpoch: return false
                }
            }
            let written = applied
            enqueueWrite { [cache, desktopId, conversation] in
                if written.isEmpty {
                    try? await cache.confirm(desktopId: desktopId, conversation: conversation, at: stamp)
                } else {
                    try? await cache.appendEvents(
                        desktopId: desktopId, conversation: conversation, epoch: result.epoch,
                        events: written, at: stamp)
                }
            }
            reconcileOutgoing()
            // `moved` in the replay: read the whole transcript again.
            if state.needsReload { return false }
        }
        confirmedAt = stamp
        isLive = true
        clearFailureNotice()
        return true
    }

    func setFailureNotice(_ error: any Error) {
        let text = SessionsMessage.text(for: error)
        notice = text
        failureNotice = text
    }

    /// Clears the notice of the last failed call, if it is still showing. Any other notice stays.
    func clearFailureNotice() {
        if let failed = failureNotice, notice == failed { notice = nil }
        failureNotice = nil
    }

    // MARK: Draft

    private func saveDraft() {
        let text = draft
        let stamp = now()
        enqueueWrite { [cache, desktopId, conversation] in
            try? await cache.saveDraft(
                desktopId: desktopId, conversation: conversation, text: text, at: stamp)
        }
    }

    private func enqueueWrite(_ work: @escaping @Sendable () async -> Void) {
        let previous = writes
        writes = Task {
            await previous?.value
            await work()
        }
    }
}
