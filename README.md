# Lanework mobile

A companion app (iOS first, Android later) for the [Lanework](https://github.com/lanework-dev/lanework) desktop app: watch your agent sessions, answer permission prompts, send a message, chat with the Assistant and read the board from your phone.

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
mise run ios:test         # package tests on the Simulator (on request, see ios/docs/ui-testing.md)
mise run ios:uitest       # XCUITest smoke tests against a mock desktop
```

### Running on an iPhone

Prerequisites: an iPhone with Developer Mode on (Settings > Privacy & Security > Developer Mode), unlocked and connected by cable or on the same Wi-Fi. After the first install, trust the developer under Settings > General > VPN & Device Management. Builds signed with a free Personal Team expire after 7 days; run the install again to renew.

1. Create the git-ignored `ios/Config/Local.xcconfig` with your own team and a development-only bundle id:

   ```
   DEVELOPMENT_TEAM = <your team id>
   LANEWORK_APP_BUNDLE_ID = <your reverse-dns prefix>.lanework.dev
   ```

   `LANEWORK_APP_BUNDLE_ID` overrides the bundle id of every variant; without it the placeholders below apply.
2. Find the device id with `mise run ios:devices`, then set it in a git-ignored `mise.local.toml`:

   ```toml
   [env]
   LANEWORK_DEVICE = "<UDID of the iPhone>"
   ```
3. `mise run ios:device` builds and signs the Dev variant, installs it and launches it. `mise run ios:build-device` only builds.

### Placeholders

- **Bundle id `dev.lanework.mobile` is a placeholder** (`.dev` and `.preview` suffixes for the other variants, set in `ios/Config/*.xcconfig`). Change it once the real id and team are decided.
- No signing team is set. Put `DEVELOPMENT_TEAM` in a git-ignored `ios/Config/Local.xcconfig`; never commit signing material.
- Discovery is by QR code, with no Bonjour in v1. The `_lanework._tcp` stub still in `ios/` is leftover and goes away with the iOS work.

## Docs

- [Architecture](docs/architecture.md)
- [Protocol](docs/protocol.md)
- [Pairing and auth](docs/pairing-and-auth.md)
- [Direction](docs/direction.md)
- [Releasing to TestFlight](docs/release.md)

Licensed under MIT, see [LICENSE](LICENSE).
