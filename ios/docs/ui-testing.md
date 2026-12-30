# Tests and the mock desktop

## Run them

```sh
mise run ios:test      # the six local packages on the Simulator, one result line each, total time
mise run ios:uitest    # XCUITest smoke tests against the mock desktop (runs ios:gen first)
```

Pick the simulator with `LANEWORK_SIM_ID=<udid>` or `LANEWORK_SIM_NAME="iPhone 16"`. With neither, a
local run uses the maintainer's simulator (`scripts/ios-destination.sh`); CI sets `CI` and must
give a name. Per-package logs: `ios/.build/test-logs/`. UI test result: `ios/.build/uitest.xcresult`.

CI (`.github/workflows/ios-tests.yml`) runs both tasks on demand (`workflow_dispatch`) and nightly,
never on a push or a pull request.

## The mock desktop

`ios/UITests/MockDesktop/` is a small stand-in for the desktop's mobile gateway. It is compiled
into the UI test bundle and listens inside the test runner process, on `127.0.0.1` with a free
port. **Why there:** the runner and the app share the simulator's loopback, so the app reaches the
mock with no second process, no fixed port and nothing to start or stop in CI; the mock lives and
dies with the test.

How the app finds it: not through a setting. The test types the mock's pairing link
(`lanework://pair?...h=127.0.0.1&p=<port>#c=<code>&k=<pin>&d=<desktop>`) into the pairing screen,
as a person would paste it. The only switch is the launch argument `-lanework-ui-test`, honoured
by `App/UITestEnvironment.swift`, which exists only where `DEBUG` is defined (the Dev variant).
It swaps the Keychain stores and the on-disk cache for in-memory ones so each launch starts
unpaired and leaves nothing behind. Preview and Release do not contain it.

What it simulates, in the wire format of `docs/protocol.md` and `docs/pairing-and-auth.md`:

- HTTPS with a self-signed P-256 certificate made at start (`SelfSignedCertificate`), kept out of the
  keychain: an unsigned Simulator runner has no keychain entitlement (error -34018), so the key and
  certificate are packed into a PKCS#12 in memory (`PKCS12`) and imported with
  `kSecImportToMemoryOnly`. Works with `CODE_SIGNING_ALLOWED=NO`, so CI needs no signing. The SPKI
  pin (base64url SHA-256 of the SubjectPublicKeyInfo) in the link. The phone's real
  `URLSessionTransport` checks it.
- `GET /v1/hello` (fresh nonce), `POST /v1/pair` with the pair proof checked
  (`"lw-pair-v1" || code || nonce || x || y`), the 6-digit SAS derived on the "Mac" side, and the
  answer held until the test calls `allowPairing()` (the Allow click) or `denyPairing()`.
- `POST /v1/ticket` with the `Lanework-Proof` JWS verified (header, six claims, `iat`, single-use
  `jti`, `jkt`, signature), then a single-use 60 second ticket.
- The `lw.v1` WebSocket: `hello` (capabilities `core`, `sessions.read`, `sessions.send`,
  `sessions.stop`, `needs`, `device.revoke`), `ping`, `projects.list`, `sessions.list` (two
  sessions), `sessions.subscribe` (a snapshot of three turns), `sessions.unsubscribe`,
  `sessions.earlier`, `needs.list` and `device.revoke` (command proof verified, answer, then 4403).
- Close codes with their `closing` event: 4401 (`closeSockets(.reauth)`), 4403 (`.revoked`,
  `.killSwitch`; the next ticket answers 403), 4409 (`.replaced`, and automatically when a second
  socket of the device opens) and 1001 (`.shutdown`).

The data comes from the contracts' golden fixtures, not copies: `project.yml` adds the Protocol
tests' `Fixtures/` folder and the Pairing tests' `command-proof-v1.json` to the UI test bundle.
Only small edits are made in code (more capabilities, a second session, a third turn, no
permission card). `MockSelfCheckTests` runs the signed `command-proof-v1.json` vectors through the
mock's proof verifier and does a pinned hello with the real transport, so a broken mock shows up
apart from a broken app.

### Not simulated

- `sessions.send`, `sessions.stop`, `permission.answer`, the Assistant and the board answer
  `unsupported_method`. Live transcript events (`delta`, `turn`) are never pushed.
- The Secure Enclave and Face ID: on the Simulator the device key is a software key.
- Tailscale, MagicDNS names, and the iOS local network prompt (the mock is on loopback).
- The desktop's rate limits, the 5 attempt limit on a code, the 10 minute idempotent replay, the
  60 second idle ping and the 12 hour socket life.
- `endpoint_changed`, the `needs` counter events and the Mac's own screens.

## Tests in the UI bundle

`ios/AGENTS.md` says Swift Testing only, XCTest only for the XCUITest smoke tests. The three smoke
tests and the two self-checks of the mock are XCTest because they live in the UI test bundle.
