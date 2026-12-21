# Direction and contracts

Written 2026-12-16 by the desktop side (lanework-public Assistant) so this repo can start. Read this first, then `architecture.md`, `protocol.md` and `pairing-and-auth.md`. Where this file and a stub disagree, this file wins until contracts exist.

## What we are building

A native iOS companion for the Lanework desktop app: watch sessions, answer permission prompts, send a prompt, stop a turn, chat with the Assistant, read the board. The phone is a remote control for a Mac that does the real work. It never runs agents itself.

Decisions made by the user:

- Full SwiftUI, iOS 18+, Swift Testing. Platforms are separate folders: `ios/` now, `android/` reserved for a future native app. No shared source across platforms.
- v1 reaches the desktop directly over Tailscale or the LAN. A relay comes later and must not change the protocol.
- Push goes through the cloud API (repo `lanework-cloud`), which holds APNs tokens and sends. Payloads carry ids and a short title only, never content.
- Desktop gateway is opt-in and off by default.

## Contracts come first

The wire types live in **`github.com/lanework-dev/contracts`** (board `lanework.dev/contracts`). The Swift models in `LaneworkProtocol` mirror them; they are never the source of truth, and neither is the desktop code. The desktop keeps a short-lived mirror (`shared/mobile.ts`) until the contracts package ships.

The first contracts card is **BE-05** on the contracts board: Mobile gateway protocol v1 (frames, commands, pairing types). Until it lands, do not invent types. Write the Swift decoders against shared JSON fixtures that live next to the contracts, so both sides test against the same bytes.

Decided so far:

- **Encoding:** JSON, one message per frame.
- **Streaming:** a cursor per session plus delta frames; when the cursor is unknown the server sends a full snapshot. Reconnect resumes from the cursor.
- **Versioning:** an integer protocol version plus capability strings in the handshake. Hide a feature when its capability is missing; never require version parity.

## Transport and pairing

- **WSS with a per-install self-signed P-256 certificate**, its SPKI hash pinned in the pairing QR. One mechanism for Tailscale and LAN. The app must pin the SPKI, not trust the system store for this host.
- Gateway binds one interface (Tailscale by default, LAN only if the user picks it), never `0.0.0.0`. Default port 47610 with a fallback range; the desktop announces a change to paired phones.
- **Pairing:** single-use code, valid 15 minutes, carried in the QR URL fragment (the fragment is never sent to a server). A SAS code shows on both screens and the user clicks Allow on the Mac.
- **Device key:** P-256 in the Secure Enclave. The phone signs each ticket request and each command.
- **Ticket:** 60 seconds, single use, to open the socket.
- Per-device revoke on the Mac, a kill switch, max 5 devices, an audit log of metadata only.

Open on the desktop side (do not build on these yet): which projects a phone sees (planned: a list chosen at pairing), Mac sleep behavior, exact port policy.

## v1 scope (what to build, in this order)

Slices from the desktop plan: 0 contracts, 1 gateway shell, 2 pairing and ticket, 3 read-only sessions, 4 send and stop, 5 permission prompts, 6 Assistant, 7 board read-only, 8 hardening. Nothing from slice 3 onward ships until pair, revoke and the kill switch are proven on the desktop.

So the phone starts with: the pairing flow (scan QR, SAS, Keychain and Secure Enclave key), the pinned WSS client, then a read-only session list and live transcript.

## Rules the phone must follow

- **Permissions:** the phone answers a prompt with only the request id and `allow once` or `deny`. There is no "Always allow" and no "allow for the session" in v1 (the stub in `protocol.md` lists one; drop it). The desktop finds the card itself, so the phone never sends inputs, paths, patterns or modes.
- **Show exactly what runs.** Render the redacted preview the desktop sends; never reformat it into something that differs from the command. Conductor-managed sessions are view-only.
- **Sending a prompt** into a shared session is allowed; a per-device switch on the Mac can require approval first. The app must handle "waiting for approval on the Mac".
- Never print or log tokens, keys or the pairing secret. Never put the pairing secret anywhere but the URL fragment and the Keychain flow.
- Sentence case, quiet UI, no " · " joined labels, no native tooltip tricks. Match the desktop's empty-state anatomy: icon, title, description, optional action.

## Where to look

- Desktop plan (git-ignored, ask the desktop Assistant for a copy if you cannot read it): `lanework-public/.agents/research/2026-12-16-mobile-gateway-plan.md`.
- How t3code and Monocode do mobile: `lanework-public/.agents/research/2026-12-16-mobile-reference.md`. Both are Expo/React Native with Swift hot paths, not SwiftUI; copy their protocol lessons (QR pairing, single-use codes, per-device revoke), not their UI stack.
- Desktop cards: BE-39 gateway, BE-40 pairing and devices, FE-238 Settings page, BE-41 push hook, on board `fuongz/lanework-public`.
