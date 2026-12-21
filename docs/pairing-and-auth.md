# Pairing and auth

Status: **byte layouts agreed with the desktop team**. The desktop is the authority. The layouts live in `github.com/lanework-dev/contracts` (branch `feat/mobile-protocol-v1`): `src/mobile/pairing.ts`, `src/mobile/ticket.ts` and the test vector `fixtures/mobile/vectors/auth-v1.json`. The byte rules are written down in contracts `src/mobile/README.md` (commit `bc2922d`) and pinned by that vector file. `LaneworkPairing` has tests that byte-match that vector.

The model: the device key is the credential. There is no shared secret to store after pairing, and no bearer token ever sits in a URL.

## Pairing flow

1. On the Mac (Settings, Mobile, Add device) the desktop makes a code: 128 bits as RFC 4648 base32 without padding (26 characters, `A-Z2-7`), single use, valid for 15 minutes. Only one code is open at a time.
2. It shows a QR: `lanework://pair?v=1&id=<code-id>&h=<host>&p=<port>&n=<magicdns-name>#c=<code>&k=<spki-pin>&d=<desktop-id>`. `id` is the code's public id and `d` the desktop's id, each 22 base64url characters. The code, the SPKI pin and the desktop id sit in the URL fragment, so they never reach a request line or a log.
3. The phone scans it and creates a P-256 key.
4. It connects over TLS and checks the server key against the pin `k`. A mismatch is a hard stop ("this is not your Mac"), never "continue anyway".
5. It calls `GET /v1/hello` for a fresh nonce, then `POST /v1/pair` with the code, a device name, the public key as a JWK (`{"kty":"EC","crv":"P-256","x":"...","y":"..."}`) and an ES256 signature (see below). That is the proof of possession.
6. The desktop checks the code (not expired, unused, at most 5 attempts) and the signature, then creates the device record.
7. Both screens show a 6-digit short authentication string (SAS), written `123 456`. The user checks that they match and presses Allow on the Mac. A photographed QR is not enough on its own.

The phone stores the pin and the desktop id.

## Several desktops

A phone can be paired with several Macs. What is per desktop and what is shared:

- **Per desktop**: the Keychain record (`PinnedDesktop`, one item per desktop id: desktop id, name, SPKI pin, host, port, MagicDNS name and the device id that Mac gave this phone), the Store data and the outbox. The pin is checked per connection against that desktop's own pin, so one Mac can never answer for another.
- **Shared**: the device key. It is one P-256 key for the whole phone; each Mac keeps the public key under its own device id, and the proofs carry that Mac's `kid` and `did`. The `LaunchKey` in the app loads it once and hands it to every desktop's client; loading asks nothing.
- **Name**: the Mac's name comes from `PairResult.desktop.name` at pairing. The contracts have no hostname field beyond that, and none was added. The person can rename a desktop on the phone; the rename is local and never sent.
- **Selection**: the id of the desktop in use is not a secret and sits in `UserDefaults`, not the Keychain. Only the selected desktop is connected.
- **Removing** one desktop sends `device.revoke` to that Mac (a Mac that lists the capability and is reachable), then deletes that desktop's record, data and outbox. The revoke asks Face ID first (see Device key); turning it down cancels the removal. The device key stays, and so do the other desktops.
- Pairing the same desktop id again replaces its record (and pin); that is the existing deliberate act.

### Encodings

- **Code.** Always upper case on the wire and in every signed byte. The desktop refuses lower case, so the phone upper-cases typed or pasted input itself.
- **Pin (`k`).** Unpadded base64url of the SHA-256 of the server certificate's SubjectPublicKeyInfo DER, 43 characters.
- **Binary values** are unpadded base64url. **Signatures** are ES256 in the JOSE form: the 64 bytes `r || s` (86 characters), never DER.
- **Public key.** `x || y`, the X9.63 point without its leading `0x04` (64 bytes).

### Pair proof

The signed data is a plain concatenation with no separator and no length prefix, 132 bytes:

| Part | Bytes |
| --- | --- |
| `"lw-pair-v1"` (domain label, ASCII) | 10 |
| code (ASCII, upper case) | 26 |
| nonce (raw bytes of `PublicHello.nonce`, base64url-decoded) | 32 |
| `x` | 32 |
| `y` | 32 |

The label keeps the signature from passing as any other proof.

### Short authentication string

```text
digest = SHA-256("lw-sas-v1" || code || x || y || pin)
          9 bytes ASCII, 26 bytes ASCII, 32, 32, 32 raw bytes (not the base64url text)
number = first 4 bytes of digest, big-endian unsigned
SAS    = number mod 1 000 000, zero-padded to 6 digits, shown as "123 456"
``` A wrong or expired code gets the same `closed` answer, so it tells an attacker nothing.

## Device key

- P-256, in the Secure Enclave, not exportable, `ThisDeviceOnly`, usable while the phone is unlocked (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, `.privateKeyUsage`). Without an enclave it is a software key in the Keychain.
- **No `.userPresence`.** Signing never asks for Face ID, Touch ID or the passcode, so connecting to a Mac (the ticket proof, and the hello) never prompts. The desktop only sees the signature and keeps the public key.
- **Trade-off.** The hardware no longer forces a biometric check on each signature: code running in the unlocked app can sign without the person. What stays: the key cannot leave the Secure Enclave or this phone, and the app's own checks (below).
- **Face ID is the app's check, not the key's.** Three places ask, each with its own `LAContext` and a clear reason, never cached:
  - the app lock ("Require Face ID to open", `AppLock`), when the setting is on;
  - **Allow once** (`permission.answer` with `allow_once` and no answers): `LaunchSigner.StepUp.confirm` runs right before the command proof is signed, every time. If the person cancels, nothing is signed or sent (`TransportError.authenticationCancelled`). Without a passcode the phone has nothing to ask with, and the check is skipped, as the app lock is.
  - **Unpair** (`device.revoke`, also when a desktop is removed from the Desktops list): the same `LaunchSigner.StepUp.confirm` runs right before the revoke proof is signed, every time (`LaunchSigner.requiresStepUp`). If the person cancels, nothing is signed or sent and the phone stays paired and keeps its saved data (`DesktopRemoval` stops on `TransportError.authenticationCancelled`). The prompt is inside the revoke call, so the removal waits up to a minute longer for it than for a Mac that is merely slow. A Mac without `device.revoke`, or one that is not connected, is never asked, so no prompt shows and the local unpair proceeds as before. The app lock and the Settings toggle still guard getting to the button.
  - Deny, a question answer, `sessions.send` and `sessions.stop` ask nothing beyond the app lock. Before this change they rode the connect-time Face ID; now they are signed without a prompt.
- **Keys from earlier builds.** Those were made with `.userPresence` and prompted on every signature. The stored item carries a version byte (`0x01` old enclave, `0x03` current, `0x02` software). At launch (`SecurityUpgrade`, before the desktops are read) an old key is replaced: the desktop records, their cached data and the key are deleted, and the pairing screen says "Security was updated. Pair your Mac again." until a Mac is paired (the notice is remembered across launches, `SecurityUpdateNotice`). The Mac only knows the old public key, so the phone must pair again; the old device row can be removed on the Mac. If a record cannot be deleted, nothing else is touched: the old key keeps working (the system asks Face ID when it signs) and the next launch tries again.

## Per-call proof

Each `POST /v1/ticket` has an empty body and carries `Authorization: Lanework-Proof <compact JWS>`. The JWS is ES256 (signature `r || s`, 64 bytes). The signing input is `base64url(header) + "." + base64url(payload)` as ASCII.

- **Header**, exactly `{"alg":"ES256","typ":"lw-ticket+jwt","kid":"<deviceId>"}`. A plain `JWT` `typ` is refused.
- **Payload**, exactly six members (the desktop rejects unknown ones): `htm` `"POST"`, `htu` `"/v1/ticket"` (the path only, no host), `iat` (integer seconds), `jti` (128 random bits, base64url, 22 characters), `did` (the device id) and `jkt`.
- **`jkt`** is the RFC 7638 thumbprint: base64url of the SHA-256 of `{"crv":"P-256","kty":"EC","x":"...","y":"..."}`, members in that order and no whitespace (43 characters).

The desktop checks the signature, `iat` within 60 seconds of its clock, that the `jti` was not used in the last 5 minutes, `htm`, `htu` and `jkt`, and that the device is not revoked. An invalid proof fails. It never falls back to anything else.

## Socket ticket

- The response to a valid proof is a 32-byte random ticket, good for 60 seconds, single use, held in memory only.
- The phone sends it in the `Sec-WebSocket-Protocol` header (`lw.v1, ticket.<value>`). It is never in the URL, so it stays out of logs and proxies.
- The socket itself has no bearer. The device identity is attached to the connection. A reconnect means a new proof and a new ticket.
- A socket lives at most 12 hours, then closes with `4401` and the phone mints a new ticket. One socket per device: a second one replaces the first (`4409`).
- Idle sockets are pinged after 60 seconds.

## Command proof

`sessions.send`, `sessions.stop`, `permission.answer` and `device.revoke` carry a `proof` member in their request frame (contracts `v0.10.1`, `src/mobile/ticket.ts`, `CommandProof`). Reads ride on the ticket and carry none. The proof is a compact ES256 JWS like the ticket proof: signature `r || s` (64 bytes), signing input `base64url(header) + "." + base64url(payload)` as ASCII.

- **Header**, exactly `{"alg":"ES256","typ":"lw-command+jwt","kid":"<deviceId>"}`.
- **Payload**, exactly nine members: `htm` `"WS"`, `htu` `"/v1/socket"`, `iat` (integer seconds), `jti` (128 random bits, base64url, 22 characters), `did`, `jkt` (as for the ticket proof), `method` (the frame's method, for example `sessions.send`), `cid` (the command's `params.clientId`) and `ph`.
- **`ph`** is base64url (43 characters) of the SHA-256 of the frame's `params` as canonical JSON (RFC 8785): members sorted by UTF-16 code units, no whitespace, minimal string escapes. `params` includes `clientId`. A proof signs one command, so another command cannot borrow it.

The desktop checks them like a ticket proof (`iat` within 60 seconds, `jti` unused, `jkt`, device not revoked) plus `method`, `cid` and `ph` against the frame.

On the phone:

- The contracts pin it with a signed vector, `fixtures/mobile/vectors/command-proof-v1.json` (two `sessions.send` commands, the second with hard escapes). `LaneworkProtocol` and `LaneworkPairing` tests carry a copy and match it byte for byte.
- `CommandProofBuilder` (`LaneworkPairing`) builds it; `JSONValue.canonicalJSON()` (`LaneworkProtocol`) makes the canonical params.
- `LaunchSigner.commandProof` signs with the kept device key and asks for nothing, except Allow once and Unpair, which first run the app's Face ID check (see Device key).
- It is signed when the frame is sent, never when it is queued, so a command waiting in the outbox never holds a stale `iat` or `jti`. A retry gets a new proof with the same `clientId`.
- If the user cancels, nothing is sent and nothing is queued: the call throws `TransportError.authenticationCancelled`, and a queued send that cannot be signed leaves the queue with an `outboxRejected` notice (code `cancelled`).

## Revoke and kill switch

- The Mac lists paired phones and can revoke each one. Revoke closes that device's sockets with `4403` and refuses its next ticket.
- The Mac's kill switch closes every socket with `4403` and keeps the paired devices.
- A device unused for 90 days must pair again.

## Scopes and projects

Each device holds scopes and a list of shared projects, chosen at pairing. See [protocol.md](protocol.md).

## Never printed

Tokens, codes and keys are never printed, logged or put in crash reports. That includes tickets, proofs, pins and the QR contents.
