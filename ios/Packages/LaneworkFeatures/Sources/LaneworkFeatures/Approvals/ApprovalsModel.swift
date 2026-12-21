import Foundation
import LaneworkProtocol
import LaneworkTransport
import Observation

/// Why the answer buttons of a card are off.
public enum ApprovalBlock: Equatable, Sendable {
    /// No live link to the Mac. Answers are never queued.
    case offline
    /// A conductor manages the prompt: view only.
    case managed

    public var message: String {
        switch self {
        case .offline: "You are offline. Connect to your Mac to answer. Nothing is queued."
        case .managed: "A conductor manages this prompt, so it is read only."
        }
    }
}

/// A short note shown after a prompt left the list.
public enum ApprovalNotice: Equatable, Sendable {
    case answered
    case answeredOnMac

    public var message: String {
        switch self {
        case .answered: "Answered"
        case .answeredOnMac: "Answered on your Mac"
        }
    }
}

/// Whether the live client asks Face ID right before it signs Allow once. `LaneworkClient` is the
/// real one; a backend that does not conform never asks.
public protocol AllowOnceStepUpReporting: Sendable {
    var allowOnceAsksFaceID: Bool { get }
}

extension LaneworkClient: AllowOnceStepUpReporting {}

/// The prompts that wait for an answer, and the answer itself: allow once or deny.
///
/// An answer is sent at once or not at all (never queued). The Face ID check happens in the
/// transport when it signs the command: Allow once asks again right before it is signed (when
/// ``allowOnceAsksFaceID``); deny and question answers reuse the authorisation the connection has.
@MainActor
@Observable
public final class ApprovalsModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        /// The last read failed. Cards already shown stay.
        case failed(String)
    }

    public private(set) var cards: [PermissionCardView] = []
    public private(set) var phase: Phase = .loading
    public private(set) var isConnected = false
    /// Set when a prompt went away because the Mac answered it. Cleared by ``dismissNotice()``.
    public private(set) var notice: ApprovalNotice?
    /// Cards with an answer in flight.
    public private(set) var answering: Set<String> = []
    /// A calm sentence per card for the last answer that did not go through.
    public private(set) var failures: [String: String] = [:]
    /// Whether tapping Allow once shows a Face ID (or passcode) check. Read once: the device key
    /// does not change kind while a desktop is attached.
    public let allowOnceAsksFaceID: Bool
    /// Cards whose Allow once passed a Face ID check that was actually shown (the answer was
    /// signed after it). Only these may say "Confirmed with Face ID".
    public private(set) var confirmedWithFaceID: Set<String> = []

    /// Called after the cards changed on their own (an event or a read), so the session list,
    /// whose rows say "Needs you", can read again too.
    public var didChange: (@MainActor () -> Void)?

    private enum AttemptKey: Equatable {
        case decision(PermissionDecision)
        case answers([String: String])
    }

    private let backend: any ApprovalsBackend
    private var isRunning = false
    /// Reused when the same answer is tried again, so the Mac applies it once.
    private var attempts: [String: (key: AttemptKey, clientId: String)] = [:]

    public init(backend: any ApprovalsBackend) {
        self.backend = backend
        allowOnceAsksFaceID = (backend as? any AllowOnceStepUpReporting)?.allowOnceAsksFaceID ?? false
    }

    /// How many prompts wait.
    public var count: Int { cards.count }

    /// Reads the cards and follows changes while the link is up. Ends when cancelled. Only one
    /// run follows the link at a time: a second call returns at once, so the app can keep this
    /// going for the whole session and a screen can still ask for it.
    public func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        let events = await backend.approvalEvents()
        let pump = Task { [weak self] in
            for await event in events { self?.apply(event) }
        }
        defer { pump.cancel() }
        for await state in await backend.states() {
            connectionChanged(state)
            if case .connected = state { await refresh() }
        }
    }

    /// The app came to the foreground: events may have been missed, so read again when linked.
    public func appDidBecomeActive() async {
        if isConnected { await refresh() }
    }

    /// Reads the waiting prompts from the Mac. On failure the cards stay.
    public func refresh() async {
        do {
            let fetched = try await backend.pendingApprovals()
            let live = Set(fetched.map(\.id))
            let changed = live != Set(cards.map(\.id))
            cards = Self.ordered(fetched)
            attempts = attempts.filter { live.contains($0.key) }
            failures = failures.filter { live.contains($0.key) }
            confirmedWithFaceID = confirmedWithFaceID.filter { live.contains($0) }
            phase = .loaded
            if changed { didChange?() }
        } catch {
            phase = .failed(ApprovalsMessage.text(for: error))
        }
    }

    func connectionChanged(_ state: ConnectionState) {
        if case .connected = state { isConnected = true } else { isConnected = false }
    }

    func apply(_ event: ApprovalEvent) {
        switch event {
        case .asked(let card):
            guard !cards.contains(where: { $0.id == card.id }) else { return }
            cards = Self.ordered(cards + [card])
            didChange?()
        case .done(let requestId):
            guard cards.contains(where: { $0.id == requestId }) else { return }
            // An answer of ours in flight finishes by itself; anything else came from the Mac.
            if !answering.contains(requestId) { remove(requestId, notice: .answeredOnMac) }
        case .needs:
            // The counter also counts waiting sessions, so it is only a signal to read again.
            Task { await refresh() }
        }
    }

    /// Why the buttons are off, or nil when the card can be answered.
    public func block(for card: PermissionCardView) -> ApprovalBlock? {
        if card.managed { return .managed }
        if !isConnected { return .offline }
        return nil
    }

    public func canAnswer(_ card: PermissionCardView) -> Bool {
        block(for: card) == nil && !answering.contains(card.id)
    }

    /// Allows this one call or denies it. Ignored when the card is read only, a question card,
    /// the phone is offline or an answer for the card is already on its way.
    public func answer(_ card: PermissionCardView, _ decision: PermissionDecision) async {
        guard !card.isQuestion else { return }
        await sendAnswer(
            card, key: .decision(decision), decision: decision, answers: nil, noticeOnSuccess: nil)
    }

    /// Sends answers for an `AskUserQuestion` card. Ignored when the card is not a question,
    /// is read only, the phone is offline, an answer is already in flight, or `answers` is empty.
    public func answer(_ card: PermissionCardView, answers: [String: String]) async {
        guard card.isQuestion,
            !answers.isEmpty,
            answers.count <= MobileLimits.answers,
            answers.values.allSatisfy({ !$0.isEmpty && $0.count <= MobileLimits.answerChars })
        else { return }
        await sendAnswer(
            card, key: .answers(answers), decision: .allowOnce, answers: answers, noticeOnSuccess: .answered)
    }

    /// Skips an `AskUserQuestion` card (`deny` without answers).
    public func skip(_ card: PermissionCardView) async {
        guard card.isQuestion else { return }
        await sendAnswer(
            card, key: .decision(.deny), decision: .deny, answers: nil, noticeOnSuccess: .answered)
    }

    private func sendAnswer(
        _ card: PermissionCardView, key: AttemptKey, decision: PermissionDecision,
        answers: [String: String]?, noticeOnSuccess: ApprovalNotice?
    ) async {
        guard canAnswer(card) else { return }
        answering.insert(card.id)
        failures[card.id] = nil
        defer { answering.remove(card.id) }
        let clientId =
            attempts[card.id].flatMap { $0.key == key ? $0.clientId : nil } ?? MobileID.make()
        attempts[card.id] = (key, clientId)
        let params = PermissionAnswerRequest(
            clientId: clientId, project: card.project, conversation: card.conversation,
            requestId: card.requestId, decision: decision, answers: answers)
        // Only Allow once on a tool call steps up; a question's answers do not.
        let stepsUp = allowOnceAsksFaceID && decision == .allowOnce && answers == nil
        do {
            try await backend.answer(params)
            remove(card.id, notice: noticeOnSuccess)
        } catch let body as ErrorBody where body.code == .gone {
            remove(card.id, notice: .answeredOnMac)
        } catch let body as ErrorBody {
            // The Mac read a signed answer, so the check was shown and passed.
            if stepsUp { confirmedWithFaceID.insert(card.id) }
            failures[card.id] = ApprovalsMessage.text(for: body)
        } catch {
            failures[card.id] = ApprovalsMessage.text(for: error)
        }
    }

    public func dismissNotice() { notice = nil }

    private func remove(_ id: String, notice: ApprovalNotice?) {
        cards.removeAll { $0.id == id }
        attempts[id] = nil
        failures[id] = nil
        confirmedWithFaceID.remove(id)
        if let notice { self.notice = notice }
        didChange?()
    }

    /// Oldest first, so the prompt that waited longest is on top; the id settles ties.
    nonisolated static func ordered(_ cards: [PermissionCardView]) -> [PermissionCardView] {
        cards.sorted { lhs, rhs in
            let (left, right) = (
                SessionsListModel.instant(lhs.askedAt), SessionsListModel.instant(rhs.askedAt)
            )
            if left != right { return left < right }
            return lhs.requestId < rhs.requestId
        }
    }
}

/// Words for what can go wrong with an answer. Never the Mac's own text, never a secret.
public enum ApprovalsMessage {
    public static func text(for error: any Error) -> String {
        if let body = error as? ErrorBody { return text(for: body) }
        switch error as? TransportError {
        case .authenticationCancelled:
            return "Face ID was cancelled. Nothing was sent."
        case .proofFailed:
            return "This phone could not confirm it is you. Nothing was sent."
        case .notConnected:
            return "You are offline. Nothing was sent."
        case .connectionLost, .network, .timeout:
            return "Your Mac did not answer. Try again."
        default:
            return "Something went wrong. Try again."
        }
    }

    public static func text(for body: ErrorBody) -> String {
        switch body.code {
        case .managed: ApprovalBlock.managed.message
        case .forbiddenScope, .unauthorized: "This phone is not allowed to answer prompts."
        case .rateLimited: "Too many requests. Try again in a moment."
        case .notReady: "Your Mac is not ready yet. Try again in a moment."
        case .revoked: "Your Mac removed this phone. Pair again to continue."
        default: "Something went wrong. Try again."
        }
    }
}
