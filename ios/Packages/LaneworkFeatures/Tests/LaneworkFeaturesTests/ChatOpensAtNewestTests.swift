import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

@MainActor
@Suite("A chat opens on its newest message", .timeLimit(.minutes(3)))
struct ChatOpensAtNewestTests {
    @MainActor @Observable final class Switcher {
        var model: TranscriptModel
        init(_ model: TranscriptModel) { self.model = model }
    }

    struct Host: View {
        let switcher: Switcher
        var body: some View {
            let chrome = AssistantHomeChrome(
                desktopName: "Mac", projects: [], selectedProjectId: nil, needsYouCount: 0)
            NavigationStack {
                TranscriptView(model: switcher.model, isAssistant: true, assistantChrome: chrome)
                    .task(id: ObjectIdentifier(switcher.model)) { await switcher.model.run() }
            }
            .environment(ShellModel())
        }
    }

    static func rig(count: Int, conversation: String) -> TranscriptRig {
        let rig = TranscriptRig(session(conversation, status: "idle"))
        let para =
            "Em khuyên thiết kế runtime và contract ngay trong việc 3, chừa chỗ cho hộp duyệt. "
        let turns = (0..<count).map { index in
            turnJSON(
                "\(conversation)t\(index)", index.isMultiple(of: 2) ? "user" : "assistant",
                "\(index) " + String(repeating: para, count: index.isMultiple(of: 2) ? 1 : 6))
        }
        let snap = snapshotResult(seq: 3, turns: turns)
        if case .snapshot(let wire) = snap.payload {
            rig.cache.seed(
                transcript: CachedTranscript(state: TranscriptState(snapshot: wire), confirmedAt: fixedNow),
                conversation: conversation)
        }
        rig.backend.script(subscribe: [.success(snap)])
        return rig
    }

    /// Where the list is, in points past the end of its content (0 or less: inside it).
    static func overshoot(_ scroll: UIScrollView) -> CGFloat {
        let maxY = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        return scroll.contentOffset.y - maxY
    }

    /// On the newest message: at most the bottom margin past the content (the first frame), and within
    /// a bubble's gap of its end. An empty screen is hundreds of points past it.
    static func restsOnNewest(_ overshoot: CGFloat) -> Bool {
        overshoot <= ChatInset.bottom + 1 && overshoot > -40
    }

    /// Never past the end of the content: the first frame may still be above the newest message.
    static func insideContent(_ overshoot: CGFloat) -> Bool { overshoot <= ChatInset.bottom + 1 }

    /// A long chat opens on its newest message, and so does the next chat the reader switches to,
    /// whatever the first one was scrolled to: the list never rests past its content (empty screen).
    @Test func aChatAndTheNextOneOpenOnTheirNewestMessage() async {
        let long = Self.rig(count: 50, conversation: "a")
        let short = Self.rig(count: 4, conversation: "b")
        let switcher = Switcher(long.model)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: Host(switcher: switcher))
        window.makeKeyAndVisible()
        func scroll() -> UIScrollView? {
            ScrollProbeTests.scrollViews(in: window).first { $0.bounds.height > 300 }
        }
        var firstSight: CGFloat?
        var after: [CGFloat] = []
        var switched = false
        let done = await waitUntil {
            pumpRunLoop()
            window.layoutIfNeeded()
            guard let list = scroll() else { return false }
            if !switched {
                if firstSight == nil { firstSight = Self.overshoot(list) }
                guard long.model.state.turns.count == 50 else { return false }
                list.contentOffset.y = 6000  // the reader scrolled up in the first chat
                switched = true
                switcher.model = short.model
                return false
            }
            guard short.model.state.turns.count == 4 else { return false }
            after.append(Self.overshoot(list))
            return after.count >= 30
        }
        #expect(done, "the second chat did not appear")
        #expect(
            firstSight.map(Self.insideContent) == true,
            "the first chat did not open on its newest message (\(firstSight ?? .nan))")
        #expect(
            after.allSatisfy(Self.insideContent) && after.dropFirst().allSatisfy(Self.restsOnNewest),
            "the second chat rests past its content or off the newest (\(after))")
    }

    /// Rows of very different heights, from the cache alone (nothing about the content changes).
    static func mixedRig() -> TranscriptRig {
        let rig = TranscriptRig(session("m", status: "idle"))
        let list = "\\n\\n- **Việc 1**: bàn làm việc\\n- **Việc 2**: tool đọc, tool ghi\\n- Việc 3: gate"
        let para = "Em khuyên thiết kế runtime và contract ngay trong việc 3, chừa chỗ cho hộp duyệt. "
        let turns = (0..<50).map { index in
            turnJSON(
                "m\(index)", index.isMultiple(of: 3) ? "user" : "assistant",
                "\(index) "
                    + String(repeating: para, count: index.isMultiple(of: 3) ? 1 : (index % 7) * 3 + 1)
                    + (index.isMultiple(of: 3) ? "" : list),
                tools: index % 4 == 1 ? [("Read", "a file")] : [])
        }
        let snap = snapshotResult(seq: 3, turns: turns)
        if case .snapshot(let wire) = snap.payload {
            rig.cache.seed(
                transcript: CachedTranscript(state: TranscriptState(snapshot: wire), confirmedAt: fixedNow),
                conversation: "m")
        }
        return rig
    }

    /// The list's height is known when it first shows: it does not change while rows are laid out
    /// one by one, which is what moved the visible part into empty space and slid it back later.
    @Test func theHeightOfAChatDoesNotChangeAfterItFirstShows() async {
        let rig = Self.mixedRig()
        let switcher = Switcher(rig.model)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: Host(switcher: switcher))
        window.makeKeyAndVisible()
        var sizes: [CGFloat] = []
        var overshoots: [CGFloat] = []
        _ = await waitUntil {
            pumpRunLoop()
            window.layoutIfNeeded()
            guard rig.model.state.turns.count == 50,
                let list = ScrollProbeTests.scrollViews(in: window).first(where: { $0.bounds.height > 300 })
            else { return false }
            sizes.append(list.contentSize.height)
            overshoots.append(Self.overshoot(list))
            return sizes.count >= 40
        }
        #expect(sizes.count >= 40)
        #expect(Set(sizes).count == 1, "the height changed while it showed: \(Set(sizes).sorted())")
        // The first frame may still be above the newest message (the scroll runs before the bar's inset
        // is applied); every frame after it rests on it.
        #expect(overshoots.first.map(Self.insideContent) == true, "\(overshoots.prefix(5))")
        #expect(overshoots.dropFirst().allSatisfy(Self.restsOnNewest), "\(overshoots.prefix(5))")
    }

    /// The Mac's snapshot arrives after the saved copy and differs from it (new text, more turns).
    @Test func aLiveSnapshotThatDiffersFromTheCacheKeepsTheNewestInView() async {
        let rig = Self.mixedRig()
        let para =
            "Phản link xong rồi anh. Cả 23 nhân chưa xác minh giờ bấm được, link nào cũng trỏ tới đúng chỗ. "
        let turns = (0..<53).map { index in
            turnJSON(
                "m\(index)", index.isMultiple(of: 3) ? "user" : "assistant",
                "\(index) "
                    + String(repeating: para, count: index.isMultiple(of: 3) ? 2 : (index % 5) * 4 + 3))
        }
        rig.backend.script(subscribe: [.success(snapshotResult(seq: 9, turns: turns))])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(
            rootView: Host(switcher: Switcher(rig.model)))
        window.makeKeyAndVisible()
        var log: [String] = []
        var connected = false
        _ = await waitUntil {
            pumpRunLoop()
            window.layoutIfNeeded()
            guard rig.model.state.turns.count >= 50,
                let list = ScrollProbeTests.scrollViews(in: window).first(where: { $0.bounds.height > 300 })
            else { return false }
            if !connected {
                connected = true
                rig.backend.emit(connectedState)
            }
            log.append(
                "\(rig.model.state.turns.count) \(Int(list.contentSize.height)) \(Int(Self.overshoot(list)))")
            return rig.model.isLive && log.count > 60 && Set(log.suffix(30)).count == 1
        }
        let offsets = log.compactMap { $0.split(separator: " ").last.flatMap { Double($0) } }
        #expect(offsets.first.map { Self.insideContent(CGFloat($0)) } == true, "\(log)")
        #expect(offsets.dropFirst().allSatisfy { Self.restsOnNewest(CGFloat($0)) }, "\(log)")
        #expect(log.last?.hasPrefix("53") == true)
    }
}
