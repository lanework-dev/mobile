import SwiftUI

/// The brand mark of an agent in its own colours, on a soft light tile so a near-black logo still
/// reads in dark mode. Nil `asset`, or a name the catalog does not have, draws `fallback` instead.
/// The marks come from thesvg (see docs/assets.md); they identify the agent and nothing more.
public struct AgentIcon<Fallback: View>: View {
    private let asset: String?
    private let size: CGFloat
    private let fallback: Fallback

    public init(asset: String?, size: CGFloat = 44, @ViewBuilder fallback: () -> Fallback) {
        self.asset = asset
        self.size = size
        self.fallback = fallback()
    }

    /// Whether the catalog holds this name.
    public static func hasIcon(_ asset: String?) -> Bool {
        guard let asset else { return false }
        return UIImage(named: asset, in: .module, compatibleWith: nil) != nil
    }

    public var body: some View {
        if Self.hasIcon(asset), let asset {
            Image(asset, bundle: .module)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .padding(size * 0.22)
                .frame(width: size, height: size)
                .background(Color(white: 0.96), in: Circle())
                .overlay { Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5) }
        } else {
            fallback
        }
    }
}

private struct AgentIconRow: View {
    static let names = ["agent-claude", "agent-opencode", "agent-antigravity", "agent-codex", "none"]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Self.names, id: \.self) { name in
                AgentIcon(asset: name) {
                    Text("?").frame(width: 44, height: 44).background(.gray.opacity(0.2), in: Circle())
                }
            }
        }
        .padding()
    }
}

#Preview("Agent icons, light") {
    AgentIconRow().preferredColorScheme(.light)
}

#Preview("Agent icons, dark") {
    AgentIconRow().background(Color.black).preferredColorScheme(.dark)
}
