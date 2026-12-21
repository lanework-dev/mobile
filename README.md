# Lanework mobile

A companion app (iOS first, Android later) for the [Lanework](https://github.com/fuongz/lanework) desktop app: watch your agent sessions, answer permission prompts, send a message, chat with the Assistant and read the board from your phone.

**Status: scaffold.** The app launches to an empty "Not paired yet" screen. There is no networking, pairing or protocol code yet.

## Folders

| Folder | What | Status |
| --- | --- | --- |
| `ios/` | SwiftUI app, iOS 18+, iPhone | scaffold: launches to a "Not paired yet" screen |
| `android/` | native Android app (Kotlin, Jetpack Compose) | reserved, not started |
| `docs/` | platform-neutral architecture, protocol, pairing and auth | stubs |

No source code is shared across platforms. Wire types come from [github.com/lanework-dev/contracts](https://github.com/lanework-dev/contracts); each platform mirrors them.

## iOS

- SwiftUI only, Swift 6 language mode, XcodeGen (`ios/project.yml`; the `.xcodeproj` is generated and git-ignored), Swift Testing.
- Local SwiftPM packages under `ios/Packages/`: `LaneworkProtocol`, `LaneworkTransport`, `LaneworkPairing`, `LaneworkStore`, `LaneworkFeatures`, `LaneworkDesign`.
- v1 reaches the desktop directly over Tailscale or the local network. A relay and push come later.

Prerequisites: Xcode, [mise](https://mise.jdx.dev) and Homebrew.

```sh
(cd ios && brew bundle)   # xcodegen, swiftlint
mise run ios:gen          # writes ios/Lanework.xcodeproj
mise run ios:build        # Dev variant, iOS Simulator, no signing
mise run ios:lint
mise run ios:format
```

### Placeholders

- **Bundle id `dev.lanework.mobile` is a placeholder** (`.dev` and `.preview` suffixes for the other variants, set in `ios/Config/*.xcconfig`). Change it once the real id and team are decided.
- No signing team is set. Put `DEVELOPMENT_TEAM` in a git-ignored `ios/Config/Local.xcconfig`; never commit signing material.
- The Bonjour service `_lanework._tcp` is a stub until the desktop gateway defines it.

## Docs

- [Architecture](docs/architecture.md)
- [Protocol](docs/protocol.md)
- [Pairing and auth](docs/pairing-and-auth.md)

Licensed under MIT, see [LICENSE](LICENSE).
