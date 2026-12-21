# Architecture

A companion app for the Lanework desktop app. The iOS app (SwiftUI, iOS 18+, iPhone) is the only platform so far; a native Android app is reserved under `android/`. Status: scaffold; this page records the intended shape.

**No source code is shared across platforms.** The single source of truth for wire types is the contracts repo ([github.com/lanework-dev/contracts](https://github.com/lanework-dev/contracts)); each platform generates or mirrors its own models from it. This root `docs/` is platform-neutral; iOS-only notes go in `ios/docs/` when there are any.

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
  LaneworkTransport  WebSocket/HTTP client, reconnect supervisor, ticket auth, outbox
  LaneworkPairing    pairing link parsing, Keychain device key, device registry client
  LaneworkStore      persistence with freshness stamps (SwiftData or GRDB, TBD)
  LaneworkFeatures   SwiftUI features, one folder each: Sessions, Chat, Approvals, Assistant, Board, Settings
  LaneworkDesign     tokens, components, empty states, icons
```

Dependencies point down: Features depends on all the others; Transport, Pairing and Store depend on Protocol; Protocol and Design depend on nothing.

## Decisions

- Monorepo, one folder per platform; no shared source code across platforms.
- iOS: full SwiftUI, iPhone only, minimum iOS 18, Swift 6 language mode.
- XcodeGen plus mise; the `.xcodeproj` is generated and git-ignored.
- Swift Testing for unit tests; a small XCUITest smoke set later, ideally against a mock desktop server.
- Observation (`@Observable`): one `@MainActor` store per feature over an actor-based transport. No TCA.
- v1 reaches the desktop directly over Tailscale or the local network. A cloud relay comes later without a protocol change.
- Push goes through the Lanework cloud API later; payloads carry ids and a short title, never command text.
- Protocol types live first in `github.com/lanework-dev/contracts`; the Swift models mirror them.

## Principles from t3code and Monocode

- Keep transport health and data freshness as separate states in the UI.
- One supervisor owns reconnects; on foreground, probe the live socket instead of reconnecting blindly.
- Cached data stays readable offline and never overwrites newer live data.
- Drafts and an outbox with idempotency keys for sends; never queue an approval.
