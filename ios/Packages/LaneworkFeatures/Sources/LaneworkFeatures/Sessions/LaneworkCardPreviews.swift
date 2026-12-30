#if DEBUG
    import LaneworkDesign
    import SwiftUI

    /// Made-up Lanework blocks, one of each kind, closed and open.
    enum LaneworkCardSamples {
        static let handoff = "<lanework_summary>Tidy the invented widget</lanework_summary>\n\nWork on W-1."

        static let session = """
            <lanework_sessions>
            Lanework adds this note: the user did not write it. A session you started has stopped:
            - 00000000-0000-0000-0000-000000000001 "Tidy the widget": finished its turn
              Its last reply:
            <session_reply>
            The widget is tidy. Two files changed and the build passes.
            </session_reply>
            Review the result, then tell the user what was done.
            </lanework_sessions>
            """

        static let waiting = """
            <lanework_sessions>
            A session you started waits on you for a permission:
            - 00000000-0000-0000-0000-000000000002 "Run the build": waits on a permission request (Bash)
            Read what each asks.
            </lanework_sessions>
            """

        static let proposal = """
            Here is the plan.
            <lanework_proposal>
            ## Split the widget
            Step 1
            Step 2
            </lanework_proposal>
            """

        static let request = """
            <lanework_conductor id="c1" lead="assistant" context="x">
            Notes for the assistant only.
            <user_request>Please tidy the widget.</user_request>
            </lanework_conductor>
            """

        static let task = """
            <task-notification>
            <task-id>t1</task-id>
            <status>completed</status>
            <summary>Agent "Check the widget" finished</summary>
            <result>All good.</result>
            </task-notification>
            """
    }

    struct LaneworkCardGallery: View {
        let startsOpen: Bool

        var body: some View {
            VStack(spacing: Space.m) {
                turn(LaneworkCardSamples.handoff, .user)
                turn(LaneworkCardSamples.request, .user)
                turn(LaneworkCardSamples.session, .user)
                turn(LaneworkCardSamples.waiting, .user)
                turn(LaneworkCardSamples.task, .user)
                turn(LaneworkCardSamples.proposal, .assistant)
            }
            .padding()
            .background(Color(uiColor: .systemBackground))
        }

        private func turn(_ text: String, _ role: LaneworkEnvelope.Role) -> some View {
            VStack(alignment: role == .user ? .trailing : .leading, spacing: Space.xs) {
                EnvelopeBlocks(
                    envelope: .parse(text, role: role), role: role, startsOpen: startsOpen)
            }
            .frame(maxWidth: .infinity, alignment: role == .user ? .trailing : .leading)
        }
    }

    #Preview("Lanework cards, light") {
        ScrollView { LaneworkCardGallery(startsOpen: false) }.preferredColorScheme(.light)
    }

    #Preview("Lanework cards, dark") {
        ScrollView { LaneworkCardGallery(startsOpen: false) }.preferredColorScheme(.dark)
    }

    #Preview("Lanework cards open, light") {
        ScrollView { LaneworkCardGallery(startsOpen: true) }.preferredColorScheme(.light)
    }

    #Preview("Lanework cards open, dark") {
        ScrollView { LaneworkCardGallery(startsOpen: true) }.preferredColorScheme(.dark)
    }
#endif
