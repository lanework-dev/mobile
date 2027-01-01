import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript scroll offsets after a push", .timeLimit(.minutes(3)))
struct ScrollProbeTests {
    static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        for child in view.subviews { found += scrollViews(in: child) }
        return found
    }

    /// The test pushes the transcript by setting `pushed`, once the tab bar is laid out.
    @MainActor @Observable final class PushTrigger { var pushed = false }

    /// The first scroll view that is tall enough to be the transcript, if it is on screen yet.
    static func transcriptScroll(in window: UIWindow) -> UIScrollView? {
        scrollViews(in: window).first { $0.bounds.height > 300 }
    }

    /// A tab bar, a stack, and the transcript pushed in.
    struct Host: View {
        let model: TranscriptModel
        let trigger: PushTrigger
        @State var path: [SessionRow] = []
        var body: some View {
            TabView {
                Tab("A", systemImage: "terminal") {
                    NavigationStack(path: $path) {
                        Button("open") { path.append(model.row) }
                            .navigationDestination(for: SessionRow.self) { _ in
                                TranscriptView(model: model).task { await model.run() }
                            }
                    }
                }
                Tab("B", systemImage: "gearshape") { Text("b") }
            }
            .onChange(of: trigger.pushed) { _, pushed in
                if pushed { path.append(model.row) }
            }
        }
    }

    @Test func theListHasNoSidewaysOffsetOnceItIsPushedIn() async {
        let rig = TranscriptRig()
        let long = "Sample message with enough words to wrap onto a second line on a small phone screen."
        let turns = (0..<8).map { index in
            turnJSON("t\(index)", index.isMultiple(of: 2) ? "user" : "assistant", "\(index) " + long)
        }
        rig.backend.script(subscribe: [.success(snapshotResult(seq: 3, turns: turns))])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let trigger = PushTrigger()
        window.rootViewController = UIHostingController(
            rootView: Host(model: rig.model, trigger: trigger))
        window.makeKeyAndVisible()
        await layOutUntilStable(window)
        trigger.pushed = true
        await until("pushed in") {
            pumpRunLoop()
            return Self.transcriptScroll(in: window) != nil
        }
        rig.backend.emit(connectedState)
        var samples: [CGRect] = []
        // Sample on every pass until the list has been still for a while, and is live and scrolled.
        let settled = await waitUntil {
            pumpRunLoop()
            window.layoutIfNeeded()
            for scroll in Self.scrollViews(in: window) where scroll.bounds.height > 300 {
                samples.append(
                    CGRect(
                        x: scroll.contentOffset.x, y: scroll.contentOffset.y,
                        width: scroll.contentSize.width, height: 0))
            }
            return rig.model.isLive && samples.last.map { $0.origin.y > 0 } == true
                && samples.count >= 30 && Set(samples.suffix(30).map { "\($0)" }).count == 1
        }
        #expect(settled, "the list did not come to rest")
        // Pushed in, the list is never wider than the screen, and after a moment it has no sideways
        // offset (the system may show 16 for a frame, and corrects itself).
        #expect(samples.allSatisfy { $0.width <= 390 })
        #expect(samples.suffix(30).allSatisfy { $0.origin.x == 0 })
        #expect(samples.last.map { $0.origin.y > 0 } == true)
    }

    /// A real transcript is long, with markdown: the list must come to rest, not keep moving.
    @Test func aLongTranscriptComesToRest() async {
        let rig = TranscriptRig()
        let paragraph = "Em kiểm tra trạng thái trước, vì lần chạy trước không rõ đã commit được chưa. "
        let turns = (0..<60).map { index in
            turnJSON(
                "t\(index)", index.isMultiple(of: 2) ? "user" : "assistant",
                "\(index) " + String(repeating: paragraph, count: index.isMultiple(of: 2) ? 1 : 4)
                    + (index.isMultiple(of: 2) ? "" : "\\n\\nSecond `paragraph` with **bold** text."))
        }
        rig.backend.script(subscribe: [.success(snapshotResult(seq: 3, turns: turns))])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let trigger = PushTrigger()
        window.rootViewController = UIHostingController(
            rootView: Host(model: rig.model, trigger: trigger))
        window.makeKeyAndVisible()
        await layOutUntilStable(window)
        trigger.pushed = true
        await until("pushed in") {
            pumpRunLoop()
            return Self.transcriptScroll(in: window) != nil
        }
        rig.backend.emit(connectedState)
        var states: [String] = []
        var restsAtBottom = false
        // Sample on every pass until it is live, rests on the newest message and has stopped moving.
        let settled = await waitUntil {
            pumpRunLoop()
            window.layoutIfNeeded()
            for scroll in Self.scrollViews(in: window) where scroll.bounds.height > 300 {
                let inset = scroll.adjustedContentInset.bottom
                let maxY = scroll.contentSize.height - scroll.bounds.height + inset
                restsAtBottom = abs(scroll.contentOffset.y - maxY) < 40
                let offset = scroll.contentOffset
                states.append("\(offset.x),\(offset.y),\(scroll.contentSize.height)")
            }
            return rig.model.isLive && restsAtBottom && states.count >= 50
                && Set(states.suffix(50)).count == 1
        }
        #expect(settled, "the list did not come to rest")
        let changes = zip(states, states.dropFirst()).filter { $0 != $1 }.count
        print("PROBE long: samples=\(states.count) changes=\(changes) last=\(states.last ?? "-")")
        // Whatever happens while it loads, the end is still.
        #expect(Set(states.suffix(50)).count == 1)
        // And it rests on the newest message, not at the top.
        #expect(restsAtBottom)
    }
}
