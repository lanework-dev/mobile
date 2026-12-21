# Architecture

A companion app for the Lanework desktop app. The iOS app (SwiftUI, iOS 18+, iPhone) is the only platform so far; a native Android app is reserved under `android/`. Status: scaffold; this page records the intended shape.

**No source code is shared across platforms.** The single source of truth for wire types is the contracts repo ([github.com/lanework-dev/contracts](https://github.com/lanework-dev/contracts)); each platform generates or mirrors its own models from it. This root `docs/` is platform-neutral; iOS-only notes go in `ios/docs/` when there are any.

Agent brand icons (thesvg, original colours, letter fallback): [assets.md](assets.md).

## Repo layout

```text
ios/       SwiftUI app, active
android/   reserved for a future native Android app (not started)
docs/      platform-neutral docs (this folder)
```

## iOS layout (`ios/`)

```text
ios/App/                 Lanework target: @main App, composition root (later: deep links, push registration)
ios/Config/              xcconfig per variant (Dev, Preview, Release)
ios/Packages/            local SwiftPM, no UI in the lower ones
  LaneworkProtocol   Codable models mirrored from @lanework/contracts; version and capabilities
  LaneworkTransport  WSS/HTTPS client with SPKI pin check, reconnect supervisor, ticket auth, outbox
  LaneworkPairing    pairing link parsing, Secure Enclave device key, proof signing
  LaneworkStore      persistence (SwiftData or GRDB, TBD): epoch, seq and desktopId, with freshness stamps
  LaneworkFeatures   SwiftUI features, one folder each: Sessions, Chat, Approvals, Assistant, Board, Settings
  LaneworkDesign     tokens, components, empty states, icons
```

Dependencies point down: Features depends on all the others; Transport, Pairing and Store depend on Protocol; Protocol and Design depend on nothing.

## Decisions

- Monorepo, one folder per platform; no shared source code across platforms.
- iOS: full SwiftUI, iPhone only, minimum iOS 18, Swift 6 language mode.
- XcodeGen plus mise; the `.xcodeproj` is generated and git-ignored.
- Swift Testing for unit tests; a small XCUITest smoke set runs against a mock desktop that lives in the UI test runner ([ios/docs/ui-testing.md](../ios/docs/ui-testing.md)). CI runs tests on demand and nightly only.
- Observation (`@Observable`): one `@MainActor` store per feature over an actor-based transport. No TCA.
- v1 reaches the desktop directly over Tailscale or the local network. A cloud relay comes later without a protocol change.
- Transport is WSS to a self-signed P-256 certificate. The SPKI pin comes from the pairing QR and is checked in the `URLSession` delegate; trust is by pin only, and a mismatch is a hard stop.
- The desktop listens on a fixed default port, 38842, and falls back to a nearby port if it is taken. It tells paired phones with an `endpoint-changed` event. The pin is the SPKI hash, not the address, so a new address needs no re-pairing.
- The QR carries host, MagicDNS name and port. The phone tries the name first, then the address. Discovery is by QR only: no Bonjour in v1 (it may come later as an option).
- The app needs `NSLocalNetworkUsageDescription` for LAN access.
- The Store keeps `epoch`, per-conversation `seq` and `desktopId`, each with a freshness stamp. A new epoch means drop the cursor and take a snapshot.
- Wire details: [protocol.md](protocol.md). Pairing and keys: [pairing-and-auth.md](pairing-and-auth.md).
- Markdown in the transcript: `LaneworkFeatures` alone depends on [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) (MIT), pinned exactly at 2.4.1. The lower packages stay free of third-party code. Assistant text renders with it, styled from the Design tokens; user text stays plain.
- A sent message shows at once as a bubble (sending, queued, waiting for the Mac to approve, sent, or failed with a retry under the same `clientId`). It is replaced by the Mac's own turn, matched by role, text and order, because a turn carries no `clientId`.
- Lanework handoff blocks in a turn (`<lanework_summary>`, `<lanework_sessions>` with `<session_reply>`, `<lanework_proposal>`, `<task-notification>`, and the `<lanework_conductor>` wrapper around `<user_request>`) are parsed by the pure `LaneworkEnvelope` into the human's bubble plus one small tappable card per block. Markdown code is never parsed; unknown tags stay text; a block that never closes leaves the whole turn raw.
- Older turns load with `sessions.earlier` (50 at a time, `before` is the oldest held turn id) when the reader scrolls to the top, live only and not saved. The session list has no event in the protocol, so it is read again every 30 seconds while the app is active, and at once on foreground. Project names are cached next to the session list (`ItemKind.project`). A queued prompt the Mac held or refused after a relaunch is remembered in memory by the client (`settledOutbox`) and shown when its conversation opens.
- Session list rows are Messages-like: an agent avatar (a letter in a tinted circle, system colours only), a bold title, a short time, a two-line detail and a blue dot when the session needs you. The list data (`SessionItem`) has the agent, `managed` (a conductor runs it) and `waitingCount`, but no last message and no assistant flag: the title is the first prompt, cleaned by the same `LaneworkEnvelope` parser as the transcript (`SessionPreview`), and only the conductor badge can be shown. A last-message preview and an assistant kind need a protocol field first.
- Lanework tags: `lanework-x` and `lanework_x` are one family (`LaneworkEnvelope.key`); `<lanework-handoff from="...">` is a "Handoff" card. The "Tasks" row and the "Lanework context" card are hidden by default and opened from a message's long-press menu, for that message only.
- Floating chat controls use `laneworkGlass` (`LaneworkDesign/Glass.swift`): real `glassEffect` on iOS 26 and a blurred material before that, with a thin border and a soft shadow; the values are `GlassTokens`. The chat's header is the system bar (floating over the list on iOS 26 via `laneworkFloatingBars`). The title is a menu with the agent, model and project. Measured in the Simulator (`ScrollOffsetTests`, the transcript pushed into a tab bar and stack): right after the push the system sets the list's content offset to x = 16 (the margin) for a frame, which shows as content flush against the left edge; on the phone it stayed until the first scroll. The list does not correct it with `position.scrollTo(x: 0)`: on a long transcript that call reset the vertical position to the top and made the list thrash while rows were laid out lazily (the app froze on opening a conversation); `ScrollOffsetTests.aLongTranscriptComesToRest` guards it. The cause of the shift was the header changing size when Stop appeared (see below). A long session title is capped so it cannot push the header wider than the screen. Every row is pinned to the list's width minus the margins, leading aligned and clipped (`ChatRowWidth`), so a row that is too wide can never push the left margin off the screen. The list scrolls from `ChatScroll.anchor` (bottom left): the old centred bottom anchor shifted the whole list sideways when a row was briefly wider than the screen, which showed as a missing left margin until the first scroll.
- Matching a sent message to its turn (`OutgoingMessage.reconciled`): strict by default (a turn that was not there at send, same text, one turn per message, oldest first). A message the Mac accepted (`.sent`) is matched more loosely, because it cannot be unsent: with no baseline it takes the newest turn with its text, and when the Mac ran it together with another it takes the new turn that holds its text as a line. Queued, held and failed messages are never matched loosely, so they are never hidden.
- Chat layout: the composer is a plain row under the list, not a `safeAreaInset` over it, so the keyboard resizes the list once. A streamed token does not notify the views: `TranscriptModel.state` takes it silently and the one streaming bubble reads `StreamBuffer`, paced by `StreamPacer`. The chat looks like Gemini, not Messages: the user's words are a blue bubble with white text on the right (`Palette.userBubble`, system blue, as in iMessage), the agent's text is a soft, lighter grey bubble on the left with the markdown inside (`Palette.canvas`, `Palette.agentBubble`; text is 18 pt at default Dynamic Type, `LaneworkFont.chatSize`), the composer is a floating frosted capsule with a soft fade under the transcript instead of a bar, and the go-to-bottom button is a small frosted circle. The header is the system navigation bar (back button, title with agent and project, Stop and a "..." menu with Tasks and Lanework context), so the swipe-back gesture and the system glass on newer iOS stay. Working shows as an iMessage-like typing bubble (three dots, the first smaller) where the agent's next bubble will appear. The header's right side is one fixed-width "..." menu (tasks, Lanework context, and Stop while the agent works): when Stop was a separate button it appeared and disappeared with the agent, the bar changed size, and the transcript under it shifted 16 points sideways (seen in the recording at the moment Stop appeared). A plain permission of the open conversation shows as a card above the composer with Deny and Allow once (`ApprovalToast`, answered through `ApprovalsModel`); questions and conductor-managed prompts keep the tap-to-open row. Bubbles use one text size (`LaneworkFont.chatSize`), 3pt between bubbles of one sender, 11pt when the sender changes, and 8pt under the last bubble. No third-party library was added for any of this.
- Several desktops (FE-06): the phone pairs with any number of Macs and works with one at a time. `AppModel` holds `desktops` (every paired desktop, sorted by name) and the selected one in `phase` (`.paired(desktop)`); `.unpaired` means the list is empty. Only the selected desktop is connected: `select(_:)` stops the old client, drops its sessions, approvals, transcripts, connection state and freshness, then connects the new one and shows its saved copy at once. Approvals, Needs you and the badge therefore follow the selected desktop only; a dot on the switcher for another desktop that needs you would need every desktop connected at once and is not built. The Sessions list is keyed by the desktop id, so a switch also resets its navigation stack. The Store was already keyed by `desktopId`, so nothing changed there.
- The switcher is `DesktopsScreen` (`LaneworkFeatures/Desktops`), a pushed screen, not a sheet: a system inset-grouped `List` with no custom surfaces. A row has a `desktopcomputer` symbol, the name, a second line (the address, plus "seen ..." for desktops that are not selected) and an accent `checkmark` on the selected one. `EditButton` is in the toolbar: Edit mode shows the standard delete controls (remove asks through a destructive confirmation dialog) and a pencil to rename; swipe and the context menu offer Rename and Remove. "Add Desktop" is its own section and pushes the pairing screen (`PairingView(embedded: true)`, which brings no stack of its own) and its scanner onto the same stack; Back cancels the pairing. A finished pairing selects the new desktop and returns to the list. It is pushed from the Sessions header (the title is the desktop's name with a small chevron) and from a row in Settings > Desktop. Selecting a desktop on the Sessions stack rebuilds that stack (`.id(desktopId)`), which pops the screen.
- A pending permission or question of the open conversation shows as a card above the composer (`ApprovalToast`) whose Answer / Allow once button opens `ApprovalSheetView`, a system-style modal sheet; conductor-managed prompts keep the tap-to-open row.
- Approvals list & sheet: the toolbar button on Sessions pushes `ApprovalsView` (the list, no stack of its own), and tapping a row or the chat toast's Answer/Allow button presents `ApprovalSheetView` via `.sheet(item:)` (an explicit exception to the no-sheets rule, styled like the system passkey dialog with `.medium`/`.large` detents). When the prompt leaves the waiting list while the sheet is open (answered here or on the Mac), the sheet dismisses itself and the `"Answered"` or `"Answered on your Mac"` notice shows on the screen underneath. Allow once, Deny, question answers and Face ID use the same `ApprovalsModel` path.
- **No sheets (with one explicit exception).** Content screens are pushed onto a `NavigationStack` and get the default Back button; `.sheet`, `.fullScreenCover` and `.popover` are used only when the user asks for one explicitly (currently only `ApprovalSheetView` for pending permission/question cards). Alerts, confirmation dialogs, menus and system pickers are not screens and are fine.
- Names: the Mac's own name comes back in the pairing answer (`PairResult.desktop.name`), so no new field was needed; it falls back to the link's name, then the host. A rename is saved on this phone only (`PinnedDesktop.renamed(to:)`, the same Keychain record) and is capped at 60 characters; pairing the same Mac again takes the Mac's name again.
- Removing a desktop runs the old Unpair flow for that desktop (`device.revoke` when the Mac is connected and lists it, waiting a few seconds for a connection that is still starting), then `store.wipe(desktopId:)`, the desktop's outbox and its pin. Other desktops stay untouched. The Mac can only be asked over its own connection, so removing a desktop that is not selected selects it first and returns to the previous one afterwards. When the removed desktop was selected, the first remaining one is selected; with none left the pairing screen shows.
- The selected desktop id is kept in `UserDefaults` (`DesktopSelectionStore`), so a relaunch reopens on the last used desktop. A phone paired before this existed has one Keychain record and no saved selection: that desktop is the first entry and is selected, with no new pairing.
- One device key serves every desktop (see [pairing-and-auth.md](pairing-and-auth.md)); the app shares the Face ID authorised key between the clients (`LaunchKey`), so switching asks for nothing.
- Push goes through the Lanework cloud API later; payloads carry ids and a short title, never command text.
- Protocol types live first in `github.com/lanework-dev/contracts`; the Swift models mirror them.

## Principles from t3code and Monocode

- Keep transport health and data freshness as separate states in the UI.
- One supervisor owns reconnects; on foreground, probe the live socket instead of reconnecting blindly.
- Cached data stays readable offline and never overwrites newer live data.
- Drafts and an outbox with idempotency keys for sends; never queue an approval.

### Transcript: no `scrollTargetLayout`, no `containerRelativeFrame` on the list

Pushed into the Sessions tab, a transcript whose `LazyVStack` carried `.scrollTargetLayout()` (or a
`containerRelativeFrame`) together with `ScrollPosition` and a horizontal padding was left scrolled
16pt sideways: agent bubbles touched the left edge and my bubbles kept a 32pt right margin. A probe
of five variants in `TabView` + `NavigationStack` isolated it (only those two modifiers gave x=16).
The list now has neither; rows take the width with `frame(maxWidth: .infinity, alignment: .leading)`
and `loadEarlier` restores the position with a `ScrollViewProxy`. `EdgeMarginTests` checks 16pt on
both sides and an ~80% bubble cap; `ScrollProbeTests` checks the offset stays 0.

The header is the agent's icon (44pt, in the bar between the back and (i) buttons, level with
them) with a glass pill right under it, separate from it (short model name with a chevron,
the project in grey; the list starts 44pt under the bar).
The icon, the pill and (i) push a details screen (not a sheet; the tab bar stays hidden):
conversation name, agent, model, project, state, data age, the task/context toggles, and Stop
while the agent runs. The "..." menu is gone. The Sessions
list has no connection banner; Settings > Connection shows the state and last update.

The chat has no "Saved copy, updated ..." / "No saved copy yet" pill either (`TranscriptView`
no longer reads `freshnessLabel`; the model still computes it). Connection state and the age of
saved data are shown only in Settings > Connection.

The Home screen (`AssistantView` inside `AppShell`'s root `NavigationStack`, FE-07) is a Gemini-style full-Assistant chat: a dark/light adaptive blue-tinted gradient background, centered star mark, greeting derived from the paired Mac's name, three Lanework suggestion rows, and an `"Ask Assistant"` composer pill with a `+` suggestions menu. Once a conversation has turns, it transitions in place into the shared `TranscriptView` layout. There is no bottom tab bar and no drawer: the top-left hamburger button pushes `Menu` (`ShellMenuView`, an inset-grouped `List` with `Sessions`, `Desktops`, and `Settings`), the header center is a native `Menu` project switcher (`projects.list` -> `assistant.open(project:)`), and the top-right avatar button (with the needs-you count badge when `> 0`) pushes `ApprovalsView`. When the Mac answers `gone`, `AssistantModel` clears any stale binding and shows `"Open Assistant once on your Mac"`.
Errors from an action you took (a failed send or load) still show above the composer.
