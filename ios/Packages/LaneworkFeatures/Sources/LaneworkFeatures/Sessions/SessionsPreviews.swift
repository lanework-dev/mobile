#if DEBUG
    // swiftlint:disable opening_brace
    // swift-format wraps long signatures with the brace on its own line.
    import Foundation
    import LaneworkProtocol
    import LaneworkTransport
    import SwiftUI

    /// Made-up data for previews. Nothing here is a real session, id or key.
    private enum PreviewData {
        static func decode<T: Decodable>(_ json: String) -> T {
            // swiftlint:disable:next force_try
            try! JSONDecoder().decode(T.self, from: Data(json.utf8))
        }

        static func session(
            _ id: String, _ title: String, status: String, managed: Bool = false, minutesAgo: Int
        ) -> SessionItem {
            let date = Date.now.addingTimeInterval(-Double(minutesAgo) * 60)
            return decode(
                """
                {"conversation":"\(id)","project":"p1","title":"\(title)","agent":"claude","model":"Opus",\
                "status":"\(status)","updatedAt":"\(date.formatted(.iso8601))",\
                "managed":\(managed),"waitingCount":0}
                """)
        }

        static let sessions = [
            session("c1", "Parse pairing links", status: "working", minutesAgo: 1),
            session("c2", "Review the protocol docs", status: "waiting", minutesAgo: 12),
            session("c3", "Fix the outbox retry", status: "idle", minutesAgo: 95),
            session("c4", "Nightly conductor run", status: "idle", managed: true, minutesAgo: 240),
            session("c5", "Flaky test hunt", status: "failed", minutesAgo: 600),
        ]

        static let snapshot: WireSnapshot = decode(
            """
            {"epoch":"e1","seq":4,"windowStart":0,"earlier":false,"cards":[],\
            "engine":{"state":"running","queued":0,"paused":false},"turns":[\
            {"id":"t1","role":"user","text":"Can you make the pairing link parser reject a missing host?",\
            "truncated":false,"tools":[]},\
            {"id":"t1b","role":"user","text":"<lanework_conductor id=c1 lead=l1>\\n\
            <assistant>Ready.</assistant>\\n\
            <user_request>Also add a test for it</user_request>\\n\
            </lanework_conductor>","truncated":false,"tools":[]},\
            {"id":"t2","role":"assistant","text":"Yes. I read the parser first, then added a check.",\
            "truncated":false,"tools":[\
            {"tool":"Read","summary":"PairingLink.swift"},\
            {"tool":"Grep","summary":"missingHost"},\
            {"tool":"Edit","summary":"PairingLink.swift, 1 change"},\
            {"tool":"Bash","summary":"mise run ios:build"},\
            {"tool":"Bash","summary":"mise run ios:lint"}]},\
            {"id":"t3","role":"assistant","text":"Running the tests now.","truncated":false,"tools":[]}]}
            """)

        static let markdownText = """
            Here is what changed.

            ## Parser

            The **host** is now *required*. `PairingLink.parse` throws `.missingHost`, see \
            [the docs](https://lanework.dev).

            - Rejects an empty host
            - Keeps the port optional
              - default `38842`

            1. Read the link
            2. Check the host

            > Quiet by design.

            ```swift
            guard let host = components.host, !host.isEmpty else { throw PairingError.missingHost }
            ```

            | Case | Result |
            | --- | --- |
            | no host | rejected |
            | host only | port 38842 |
            """

        static let markdownSnapshot: WireSnapshot = {
            let data = (try? JSONEncoder().encode(markdownText)) ?? Data()
            let text = String(bytes: data, encoding: .utf8) ?? "\"\""
            return decode(
                """
                {"epoch":"e1","seq":2,"windowStart":0,"earlier":false,"cards":[],\
                "engine":{"state":"idle","queued":0,"paused":false},"turns":[\
                {"id":"t1","role":"user","text":"Summarise the parser change.","truncated":false,"tools":[]},\
                {"id":"t2","role":"assistant","text":\(text),"truncated":false,"tools":[\
                {"tool":"Edit","summary":"PairingLink.swift, 1 change"}]}]}
                """)
        }()
    }

    private struct PreviewBackend: SessionsBackend {
        var connected = true
        var queued: [QueuedSend] = []
        var snapshot = PreviewData.snapshot

        func states() async -> AsyncStream<ConnectionState> {
            AsyncStream { continuation in
                if connected { continuation.yield(.connected(Endpoint(host: "mac.local", port: 38842))) }
            }
        }

        func notices() async -> AsyncStream<TransportNotice> { AsyncStream { _ in } }
        func transcriptUpdates() async -> AsyncStream<TranscriptUpdate> { AsyncStream { _ in } }
        func projects() async throws -> [ProjectItem] {
            [PreviewData.decode(#"{"id":"p1","name":"lanework","waitingCount":1}"#)]
        }
        func sessions(project: String, cursor: String?) async throws -> SessionsListResult {
            PreviewData.decode(#"{"items":\#(encode(PreviewData.sessions)),"nextCursor":null}"#)
        }
        func subscribe(project: String, conversation: String, after: Int?) async throws
            -> SubscribeReply
        {
            let json = encode(snapshot)
            return PreviewData.decode(
                #"{"subscription":"s1","epoch":"e1","seq":4,"events":null,"snapshot":\#(json)}"#)
        }
        func unsubscribe(subscription: String) async {}
        func send(_ params: SessionsSendParams) async throws -> SessionsSendResult {
            throw TransportError.notConnected
        }
        func stop(_ params: SessionsStopParams) async throws {}
        func enqueueSend(_ params: SessionsSendParams) async throws {}
        func queuedSends(conversation: String) async -> [QueuedSend] { queued }
        func earlier(project: String, conversation: String, before: String) async throws
            -> SessionsEarlierResult
        {
            PreviewData.decode(#"{"turns":[],"earlier":false}"#)
        }
        func settledSends(conversation: String) async -> [SettledSend] { [] }
        func forgetSettled(clientId: String) async {}
        func heldSends(conversation: String) async -> [HeldSendRecord] { [] }
        func recordHeld(sendId: String, params: SessionsSendParams) async {}
        func forgetHeld(clientId: String) async {}

        private func encode(_ value: some Encodable) -> String {
            String(bytes: (try? JSONEncoder().encode(value)) ?? Data(), encoding: .utf8) ?? "null"
        }
    }

    private struct PreviewCache: SessionsCaching {
        var withData = false
        var snapshot = PreviewData.snapshot

        func replaceSessions(desktopId: String, _ items: [SessionItem], at date: Date) async throws {}
        func sessions(desktopId: String) async throws -> [SessionItem] {
            withData ? PreviewData.sessions : []
        }
        func sessionsConfirmed(desktopId: String) async -> Date? {
            withData ? .now.addingTimeInterval(-300) : nil
        }
        func replaceProjects(desktopId: String, _ items: [ProjectItem], at date: Date) async throws {}
        func projects(desktopId: String) async throws -> [ProjectItem] { [] }
        func saveAssistantConversation(
            desktopId: String, project: String, conversation: String, at date: Date
        ) async throws {}
        func assistantConversation(desktopId: String) async throws -> CachedAssistantConversation? { nil }
        func clearAssistantConversation(desktopId: String, at date: Date) async throws {}
        func storeSnapshot(desktopId: String, conversation: String, snapshot: WireSnapshot, at date: Date)
            async throws
        {}
        func appendEvents(
            desktopId: String, conversation: String, epoch: String, events: [AppliedEvent], at date: Date
        ) async throws {}
        func transcript(desktopId: String, conversation: String) async throws -> CachedTranscript {
            CachedTranscript(
                state: withData ? TranscriptState(snapshot: snapshot) : TranscriptState(),
                confirmedAt: withData ? .now.addingTimeInterval(-300) : nil)
        }
        func confirm(desktopId: String, conversation: String, at date: Date) async throws {}
        func saveDraft(desktopId: String, conversation: String, text: String, at date: Date) async throws {}
        func draft(desktopId: String, conversation: String) async throws -> String? { nil }
    }

    @MainActor
    private func previewTranscript(
        index: Int = 0, connected: Bool = true, cached: Bool = false, markdown: Bool = false,
        queued: [QueuedSend] = []
    ) -> TranscriptModel {
        let row = SessionRow(item: PreviewData.sessions[index], projectName: "lanework")
        return TranscriptModel(
            row: row, desktopId: "d1",
            backend: PreviewBackend(
                connected: connected, queued: queued,
                snapshot: markdown ? PreviewData.markdownSnapshot : PreviewData.snapshot),
            cache: PreviewCache(
                withData: cached, snapshot: markdown ? PreviewData.markdownSnapshot : PreviewData.snapshot))
    }

    /// What the Assistant does with a chat: the view, and the model running while it shows.
    private struct PreviewTranscriptScreen: View {
        @State var model: TranscriptModel

        var body: some View {
            TranscriptView(model: model).task { await model.run() }
        }
    }

    private struct OutgoingGallery: View {
        var body: some View {
            VStack(spacing: 16) {
                OutgoingRow(
                    message: message("Sending now", .sending), showStatus: true, retry: {}, dismiss: {})
                OutgoingRow(
                    message: message("Queued while offline", .queued), showStatus: true, retry: {},
                    dismiss: {})
                OutgoingRow(
                    message: message("Held for approval", .held), showStatus: true, retry: {}, dismiss: {})
                OutgoingRow(
                    message: message("Held, then the Mac restarted", .unknown), showStatus: true,
                    retry: {}, dismiss: {})
                OutgoingRow(
                    message: message("Sent, waiting for the Mac", .sent), showStatus: true, retry: {},
                    dismiss: {})
                OutgoingRow(
                    message: message("Did not go", .failed("Face ID was cancelled. Nothing was sent.")),
                    showStatus: true, retry: {}, dismiss: {})
            }
            .padding()
        }

        private func message(_ text: String, _ phase: OutgoingMessage.Phase) -> OutgoingMessage {
            OutgoingMessage(clientId: text, text: text, phase: phase, knownTurns: [])
        }
    }

    #Preview("Transcript, light") {
        NavigationStack { PreviewTranscriptScreen(model: previewTranscript()) }.preferredColorScheme(.light)
    }

    #Preview("Transcript, dark") {
        NavigationStack { PreviewTranscriptScreen(model: previewTranscript()) }.preferredColorScheme(.dark)
    }

    #Preview("Markdown, light") {
        NavigationStack { PreviewTranscriptScreen(model: previewTranscript(cached: true, markdown: true)) }
            .preferredColorScheme(.light)
    }

    #Preview("Markdown, dark") {
        NavigationStack { PreviewTranscriptScreen(model: previewTranscript(cached: true, markdown: true)) }
            .preferredColorScheme(.dark)
    }

    #Preview("Conversation with a queued message, light") {
        NavigationStack {
            PreviewTranscriptScreen(
                model: previewTranscript(
                    connected: false, cached: true,
                    queued: [QueuedSend(clientId: "q1", text: "Also run the linter")]))
        }
        .preferredColorScheme(.light)
    }

    #Preview("Conversation with a queued message, dark") {
        NavigationStack {
            PreviewTranscriptScreen(
                model: previewTranscript(
                    connected: false, cached: true,
                    queued: [QueuedSend(clientId: "q1", text: "Also run the linter")]))
        }
        .preferredColorScheme(.dark)
    }

    #Preview("Sent message states, light") {
        OutgoingGallery().preferredColorScheme(.light)
    }

    #Preview("Sent message states, dark") {
        OutgoingGallery().preferredColorScheme(.dark)
    }

    #Preview("Transcript saved copy, light") {
        NavigationStack {
            PreviewTranscriptScreen(model: previewTranscript(connected: false, cached: true))
        }
        .preferredColorScheme(.light)
    }

    #Preview("Transcript read only, dark") {
        NavigationStack { PreviewTranscriptScreen(model: previewTranscript(index: 3)) }
            .preferredColorScheme(.dark)
    }
// swiftlint:enable opening_brace
#endif
