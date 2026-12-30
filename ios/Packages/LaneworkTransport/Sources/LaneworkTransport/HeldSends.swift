import Foundation
import LaneworkProtocol

/// A prompt the Mac holds for approval and the phone has not heard the end of (contracts 0.15.0).
/// Kept in memory since launch, like ``SettledOutboxItem``: a screen opened later still shows it.
public struct HeldSendRecord: Codable, Equatable, Sendable {
    /// How it ended, as the phone may say it.
    public enum End: String, Codable, Equatable, Sendable {
        case sent
        case denied
        case expired
        case failed
        /// A new desktop run, or 24 hours: the phone cannot know. Never shown as sent.
        case unknown

        init?(_ state: SendState) {
            switch state {
            case .sent: self = .sent
            case .denied: self = .denied
            case .expired: self = .expired
            case .failed: self = .failed
            case .unknown: return nil
            }
        }
    }

    public let sendId: String
    public let clientId: String
    public let project: String
    public let conversation: String
    public let text: String
    public let since: Date
    public var end: End?

    /// Creates a record.
    public init(
        sendId: String, clientId: String, project: String, conversation: String, text: String,
        since: Date, end: End? = nil
    ) {
        self.sendId = sendId
        self.clientId = clientId
        self.project = project
        self.conversation = conversation
        self.text = text
        self.since = since
        self.end = end
    }
}

/// An end that came before its record, as saved.
struct EarlyEnd: Codable, Equatable {
    let sendId: String
    let end: HeldSendRecord.End
    let since: Date
}

/// The phone's ledger of held prompts. Plain values, owned by ``LaneworkClient``.
struct HeldSendLedger {
    /// Open prompts live 24 hours here, the desktop's own memory of ended ones.
    static let lifetime: TimeInterval = 24 * 3600
    private static let cap = 50

    private(set) var records: [HeldSendRecord] = []
    /// Ends whose `sendId` no record names yet: the answer of `sessions.send` was lost. They wait for
    /// the retry (same `clientId`) that answers with that `sendId`.
    private var early: [String: (end: HeldSendRecord.End, at: Date)] = [:]
    /// The desktop run the ledger belongs to; saved with it, so a restart still sees a new run.
    private(set) var epoch: String?

    /// What is kept between launches.
    struct Snapshot: Codable, Equatable {
        var records: [HeldSendRecord]
        var early: [EarlyEnd]
        var epoch: String?
    }

    var snapshot: Snapshot {
        Snapshot(
            records: records,
            early: early.map { EarlyEnd(sendId: $0.key, end: $0.value.end, since: $0.value.at) },
            epoch: epoch)
    }

    init() {}

    init(_ snapshot: Snapshot) {
        records = Array(snapshot.records.suffix(Self.cap))
        for item in snapshot.early.prefix(Self.cap) { early[item.sendId] = (item.end, item.since) }
        epoch = snapshot.epoch
    }

    /// Reads a saved ledger. Anything missing or unreadable is an empty ledger, never a failure.
    init(saved data: Data?) {
        guard let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            self.init()
            return
        }
        self.init(snapshot)
    }

    /// What a launch loaded goes under what this one already noted.
    mutating func merge(_ loaded: HeldSendLedger) {
        let current = self
        self = loaded
        for item in current.records where !records.contains(where: { $0.sendId == item.sendId }) {
            records.append(item)
        }
        for (sendId, value) in current.early where early[sendId] == nil { early[sendId] = value }
        if let epoch = current.epoch { self.epoch = epoch }
    }

    /// Adds a held prompt. Returns true when it was new; an end that came first is applied at once.
    mutating func record(sendId: String, params: SessionsSendParams, at now: Date) -> Bool {
        guard !records.contains(where: { $0.sendId == sendId }) else { return false }
        var item = HeldSendRecord(
            sendId: sendId, clientId: params.clientId, project: params.project,
            conversation: params.conversation, text: params.text, since: now, end: nil)
        if let known = early.removeValue(forKey: sendId) { item.end = known.end }
        records.append(item)
        if records.count > Self.cap { records.removeFirst(records.count - Self.cap) }
        return true
    }

    /// Applies an end: the first one for a `sendId` wins and repeats change nothing. Returns true when
    /// a record changed.
    mutating func apply(_ event: SendStateEvent, at now: Date) -> Bool {
        guard let end = HeldSendRecord.End(event.state) else { return false }
        if let index = records.firstIndex(where: { $0.sendId == event.sendId }) {
            guard records[index].end == nil else { return false }
            records[index].end = end
            return true
        }
        early = early.filter { now.timeIntervalSince($0.value.at) < Self.lifetime }
        if early[event.sendId] == nil, early.count < Self.cap { early[event.sendId] = (end, now) }
        return false
    }

    /// A new desktop run forgot every prompt still open: say so instead of guessing.
    /// Returns true when any record changed.
    mutating func observe(epoch new: String) -> Bool {
        defer { epoch = new }
        guard let old = epoch, old != new else { return false }
        early.removeAll()
        return expireOpen { _ in true }
    }

    /// The same for an open prompt older than 24 hours.
    mutating func expireOld(at now: Date) -> Bool {
        expireOpen { now.timeIntervalSince($0.since) >= Self.lifetime }
    }

    mutating func forget(clientId: String) {
        records.removeAll { $0.clientId == clientId }
    }

    private mutating func expireOpen(_ test: (HeldSendRecord) -> Bool) -> Bool {
        var changed = false
        for index in records.indices where records[index].end == nil && test(records[index]) {
            records[index].end = .unknown
            changed = true
        }
        return changed
    }
}
