import Foundation
import Synchronization

/// Fans one value out to any number of `AsyncStream` consumers.
///
/// Each consumer's buffer is bounded: a consumer that falls more than `limit` values behind (a busy
/// main actor during a transcript burst) loses the oldest ones instead of growing memory without
/// end. That is safe for what flows through here: a state stream only needs the newest value, and
/// transcript events carry a `seq`, so a dropped one shows as a gap and the transcript subscribes
/// again from its cursor.
final class Broadcaster<Element: Sendable>: Sendable {
    /// Values held per consumer before the oldest are dropped.
    static var defaultLimit: Int { 1_024 }

    private struct Box {
        var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
        var last: Element?
    }

    private let box = Mutex(Box())
    let limit: Int

    init(limit: Int = defaultLimit) {
        self.limit = max(1, limit)
    }

    /// A new stream. With `replayLast`, it starts with the latest value, so a late
    /// subscriber sees the current state.
    func stream(replayLast: Bool) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream(bufferingPolicy: .bufferingNewest(limit))
        let id = UUID()
        box.withLock { box in
            box.continuations[id] = continuation
            if replayLast, let last = box.last { continuation.yield(last) }
        }
        continuation.onTermination = { [weak self] _ in
            self?.box.withLock { $0.continuations[id] = nil }
        }
        return stream
    }

    func yield(_ element: Element) {
        box.withLock { box in
            box.last = element
            for continuation in box.continuations.values { continuation.yield(element) }
        }
    }

    /// Ends every current stream, so a consumer's `for await` loop returns instead of waiting for
    /// a value that never comes. Not terminal: a stream made afterwards works as usual, so a client
    /// that is started again keeps serving new subscribers.
    func finish() {
        // Finishing runs `onTermination`, which takes the lock: finish outside of it.
        let ended = box.withLock { box in
            defer { box.continuations = [:] }
            return Array(box.continuations.values)
        }
        for continuation in ended { continuation.finish() }
    }
}
