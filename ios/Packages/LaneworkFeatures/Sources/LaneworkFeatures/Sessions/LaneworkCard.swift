import Foundation

/// A machine block as one tappable row.
struct LaneworkCard: Equatable, Sendable {
    enum Kind: Sendable {
        case handoff, session, proposal, backgroundTask, context
    }

    let kind: Kind
    /// The headline, for example "Session finished".
    let title: String
    /// One line under the headline, for example the session's own title.
    let subtitle: String?
    /// What the row opens to. Nil when the headline and subtitle say it all.
    let detail: String?
    /// The block's own text, when `detail` is not all of it.
    let raw: String?
}
