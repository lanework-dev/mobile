import LaneworkDesign
import LaneworkProtocol
import SwiftUI
import Testing
import UIKit

@testable import LaneworkFeatures

/// Agent bubbles and my bubbles keep the same 16pt margin from the screen edges.
@MainActor
@Suite("Chat edge margins", .timeLimit(.minutes(3)))
struct EdgeMarginTests {
    private struct Shot {
        let data: [UInt8]
        let width: Int
        let height: Int
    }

    private func rows(_ role: String) -> some View {
        let text = "Sample message that is long enough to wrap onto a second and third line here."
        let turn: TurnView = decoded(TurnView.self, turnJSON("t0", role, text))
        let row = ChatRow(id: "t-0", kind: .turn(turn), grouped: false)
        return ChatRowView(row: row, retry: { _ in }, dismiss: { _ in })
            .modifier(ChatRowWidth())
            .padding(.horizontal, Space.m)
            .frame(width: 390)
            .background(Color.white)
            .environment(\.colorScheme, .light)
    }

    private func shot(of view: some View) -> Shot? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let width = image.width
        let height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Shot(data: data, width: width, height: height)
    }

    /// The first and last column that is not the white page.
    private func extent(_ shot: Shot) -> (first: Int, last: Int) {
        var first = shot.width
        var last = 0
        for row in 0..<shot.height {
            for column in 0..<shot.width {
                let index = (row * shot.width + column) * 4
                if shot.data[index] < 248 || shot.data[index + 1] < 248 || shot.data[index + 2] < 248 {
                    first = min(first, column)
                    last = max(last, column)
                }
            }
        }
        return (first, last)
    }

    @Test func agentLeadingInsetEqualsMyTrailingInset() throws {
        let agent = try #require(shot(of: rows("assistant")))
        let mine = try #require(shot(of: rows("user")))
        let agentLeading = extent(agent).first
        let myTrailing = mine.width - 1 - extent(mine).last
        #expect(abs(agentLeading - 16) <= 1, "agent leading \(agentLeading)")
        #expect(abs(myTrailing - 16) <= 1, "my trailing \(myTrailing)")
        #expect(abs(agentLeading - myTrailing) <= 1)
    }

    @Test func bubblesTakeAtMostAboutEightyPercentOfTheRow() throws {
        let agent = try #require(shot(of: rows("assistant")))
        let mine = try #require(shot(of: rows("user")))
        let row = 390.0 - 32
        let agentWidth = Double(extent(agent).last - extent(agent).first + 1)
        let myWidth = Double(extent(mine).last - extent(mine).first + 1)
        #expect(agentWidth <= row * 0.81, "agent \(agentWidth)")
        #expect(myWidth <= row * 0.81, "mine \(myWidth)")
    }
}
