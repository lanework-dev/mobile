import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

@MainActor
@Suite("Transcript scroll offsets after a push")
struct ScrollProbeTests {
    static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        for child in view.subviews { found += scrollViews(in: child) }
        return found
    }

    /// The Sessions tab as the app builds it: a tab bar, a stack, and the transcript pushed in.
    struct Host: View {
        let model: TranscriptModel
        @State var path: [SessionRow] = []
        var body: some View {
            TabView {
                Tab("A", systemImage: "terminal") {
                    NavigationStack(path: $path) {
                        Button("open") { path.append(model.row) }
                            .navigationDestination(for: SessionRow.self) { _ in
                                TranscriptScreen(model: model)
                            }
                    }
                }
                Tab("B", systemImage: "gearshape") { Text("b") }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                path.append(model.row)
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
        window.rootViewController = UIHostingController(rootView: Host(model: rig.model))
        window.makeKeyAndVisible()
        try? await Task.sleep(for: .milliseconds(900))
        rig.backend.emit(connectedState)
        var samples: [CGRect] = []
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(20))
            for scroll in Self.scrollViews(in: window) where scroll.bounds.height > 300 {
                samples.append(
                    CGRect(
                        x: scroll.contentOffset.x, y: scroll.contentOffset.y,
                        width: scroll.contentSize.width, height: 0))
            }
        }
        // Pushed in, the list is never wider than the screen, and after a moment it has no sideways
        // offset (the system may show 16 for a frame, and corrects itself).
        #expect(samples.allSatisfy { $0.width <= 390 })
        #expect(samples.suffix(40).allSatisfy { $0.origin.x == 0 })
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
        window.rootViewController = UIHostingController(rootView: Host(model: rig.model))
        window.makeKeyAndVisible()
        try? await Task.sleep(for: .milliseconds(900))
        rig.backend.emit(connectedState)
        var states: [String] = []
        var restsAtBottom = false
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(20))
            for scroll in Self.scrollViews(in: window) where scroll.bounds.height > 300 {
                let inset = scroll.adjustedContentInset.bottom
                let maxY = scroll.contentSize.height - scroll.bounds.height + inset
                restsAtBottom = abs(scroll.contentOffset.y - maxY) < 40
                let offset = scroll.contentOffset
                states.append("\(offset.x),\(offset.y),\(scroll.contentSize.height)")
            }
        }
        let changes = zip(states, states.dropFirst()).filter { $0 != $1 }.count
        print("PROBE long: samples=\(states.count) changes=\(changes) last=\(states.last ?? "-")")
        // Whatever happens while it loads, the last second is still.
        #expect(Set(states.suffix(50)).count == 1)
        // And it rests on the newest message, not at the top.
        #expect(restsAtBottom)
    }
}
