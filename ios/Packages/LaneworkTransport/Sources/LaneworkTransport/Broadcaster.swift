import Foundation
import os

/// Fans one value out to any number of `AsyncStream` consumers.
final class Broadcaster<Element: Sendable>: Sendable {
    private struct Box {
        var continuations: [UUID: AsyncStream<Element>.Continuation] = [:]
        var last: Element?
    }

    private let box = OSAllocatedUnfairLock(initialState: Box())

    /// A new stream. With `replayLast`, it starts with the latest value, so a late
    /// subscriber sees the current state.
    func stream(replayLast: Bool) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        box.withLock { box in
            box.continuations[id] = continuation
            if replayLast, let last = box.last { continuation.yield(last) }
        }
        continuation.onTermination = { [box] _ in
            box.withLock { $0.continuations[id] = nil }
        }
        return stream
    }

    func yield(_ element: Element) {
        box.withLock { box in
            box.last = element
            for continuation in box.continuations.values { continuation.yield(element) }
        }
    }
}
