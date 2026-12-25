# Protocol

Status: **mirrors `github.com/lanework-dev/contracts`, tag `v0.15.0`** (`src/mobile/`, `@lanework/contracts` 0.15.0). The contracts are the source of truth; the Swift models in `ios/Packages/LaneworkProtocol` follow them, never the other way round. Golden JSON fixtures live in the contracts under `fixtures/mobile/`; the package tests carry a copy (`Tests/LaneworkProtocolTests/Fixtures`). Re-copy them when the contracts change.

An earlier draft of this file (from the desktop gateway plan) differed from the contracts. Where they disagree the contracts win; the differences are listed at the end.

How the phone pairs and signs is in [pairing-and-auth.md](pairing-and-auth.md). The pairing and ticket types (`pairing.ts`, `ticket.ts`, `DeviceKey`, `PublicHello`) belong to `LaneworkPairing`, not to this package.

## Where each type lives

| Contracts file | Swift file | Holds |
| --- | --- | --- |
| [`protocol.ts`](https://github.com/lanework-dev/contracts/blob/v0.15.0/src/mobile/protocol.ts) | `Envelope.swift`, `Hello.swift` | frames, error codes, `Hello`, `HelloResult`, capabilities |
| `device.ts` (`Scope`, `DeviceView`) | `Constants.swift`, `Hello.swift` | scopes, the device record |
| `sessions.ts` | `Sessions.swift` | projects, session rows, engine state |
| `transcript.ts` | `Transcript.swift` | snapshot, turns, events, cursor rules (`ConversationCursor`) |
| `permissions.ts` | `Permissions.swift` | card view, question view, answer request |
| `needs.ts` | `Needs.swift` | needs items, assistant message |
| `board.ts` | `Board.swift` | read-only board and card detail |
| `methods.ts` | `Methods.swift`, `Commands.swift` | method table and each method's params and result |
| `events.ts` | `Events.swift` | `transcript`, `permission`, `permission_done`, `needs`, `endpoint_changed`, `closing` |

## What the models do

- **Frames.** One JSON text frame per message. `MobileEnvelope` is `request` (`id`, `method`, `params`, optional `proof`), `response` (`id`, `ok`, then `result` or `error`) or `event` (`event`, `data`, and `sub` and `seq` for a subscription). `params`, `result` and `data` are `JSONValue`, decoded into the method's type with `decoded(as:)`.
- **Versioning.** `hello` carries one integer `protocol` (the highest the phone speaks); the chosen version is the lower of the two. Features switch on by capability string (`Capability`), never by version. A frame carries no version.
- **Unknown values degrade.** Every enum (`WireEnum`) has an `.unknown(raw)` case: error codes, scopes, statuses, roles, closing reasons, board roles and priorities, methods. Tagged unions (`TranscriptEvent`, `NeedsItem`, `MobileEnvelope`) have an `.unknown(kind:)` case. Unknown fields are ignored. An unknown event name is ignored, never a reason to close the socket.
- **Idempotency.** Every command's params hold `clientId` (a UUID, made by `MobileID.make()`). Reuse the same one when retrying the same command; the desktop replays its answer for 10 minutes. `sessions.send`, `sessions.stop`, `permission.answer` and `device.revoke` also carry a signed `proof` (`MobileMethod.requiresProof`).
- **Cursors.** `seq` is per conversation, `epoch` per desktop run. A new epoch means drop every cursor and take a snapshot. `sessions.subscribe` with `after` answers the missed events, or a snapshot when the desktop no longer holds them (`SessionsSubscribeResult.payload`). `ConversationCursor.verdict` says apply, drop, gap or new epoch.
- **Matching a sent message to its turn.** A `TurnView` carries `id`, `role`, `text`, `truncated`, `tools` and `at`, and no `clientId`, so the phone cannot match by key. It matches a user turn with the same text that was not there when the message was sent, oldest message first.
- **Permission answers.** `decision` is `allow_once` or `deny`, nothing else; there is no allow for the session. `answers` is for question cards only. The phone never sends a tool input, path, folder, rule or mode.

## Errors and closing

Fourteen codes (`ErrorCode`): `unauthorized`, `forbidden_scope`, `rate_limited`, `gone`, `managed`, `worker`, `terminal`, `not_ready`, `invalid`, `unsupported_capability`, `unsupported_method`, `revoked`, `too_large`, `internal`. `retryable` says whether the same request may be sent again. Before closing, the desktop sends a `closing` event with a reason (`shutdown`, `restart`, `address_changed`, `revoked`, `kill_switch`, `reauth`, `replaced`).

Close codes (`CloseCode`) come from `MOBILE_CLOSE_CODES` in contracts `src/mobile/events.ts`: 1001 going away (`shutdown`, `restart`, `address_changed`; reconnect with backoff), 4401 `reauth` (mint a new ticket), 4403 `revoked` or `kill_switch` (do not retry), 4409 `replaced` (stay quiet). The code always arrives; the `closing` event may be lost, so act on the code and read the reason when there is one.

`sessions.subscribe` answers `events` with a null `snapshot`, or a snapshot with null `events` (contracts `SessionsSubscribeResult`); any other mix throws and the caller subscribes again without `after`. `sessions.send` answers `held: true` when the device's "sending requires approval on the Mac" switch holds the prompt: it is not sent yet. A message that waited in the outbox reports the same flag when it is delivered (`outboxDelivered(held:)`), so the phone shows it as waiting for the Mac, not sent.

## Assumptions (not defined in the contracts)

- Timestamps stay ISO-8601 strings; the models do not parse them.
- A missing `params`, `result` or `data` reads as an empty object.
- The Swift models are lenient decoders. The contracts' checkers are strict (they refuse unknown fields, long strings and bad enums); the phone never needs to enforce that on frames it receives, only to respect the limits (`MobileLimits`) on frames it sends.

## Differences from the earlier draft

The draft described a `{v, id, t, m, p}` envelope, `hello` with `protocol: { min, max }`, eleven error codes, scoped error names such as `forbidden` and `unsupported`, and a `sessions.send` result of `{ engine }`. The contracts use the `type`, `method`, `params` envelope with no per-frame version, a single `protocol` integer, fourteen codes, and `{ engine, held }`. `held` means the Mac must approve the prompt first.

## Not exposed

Terminal output, files and diffs, git operations, credentials, MCP tool lists, permission rules, and raw tool input or output. Adding any of these needs a new scope and a new capability. Board writes, including a lane move, are not in v1.

## Capabilities the phone names

Capabilities are named both ways in `hello`. The desktop's list (`HelloResult.capabilities`) switches features on in the app. The phone's list (`Capability.phone`) decides which **events** the desktop pushes: in the contracts' `MOBILE_EVENTS`, `transcript` needs `sessions.read`; `permission`, `permission_done` and `needs` need `needs`; `endpoint_changed` and `closing` need `core`. A phone that names only `core` gets no live approvals or counter (requests such as `needs.list` still work, which hides the bug until the app is relaunched). The phone names `core`, `sessions.read`, `sessions.send`, `sessions.stop`, `permissions.answer` and `needs`.

Approvals stay live like this: `permission` adds a card, `permission_done` removes one (a note says when the Mac answered it), `needs` makes the phone read `needs.list` again, and every reconnect and every return to the foreground does the same.

## Assistant in v0.15.0

The contracts provide `Capability.assistant` (`"assistant"`), `Scope.assistantChat` (`"assistant:chat"`), and `assistant.open` (`{ clientId, project }` -> `{ conversation }`, returning `gone` when the Assistant has never been opened on the Mac). Once opened, `conversation` is an ordinary conversation id used with `sessions.subscribe`, `sessions.send`, `sessions.stop`, and `sessions.earlier`.

`assistant.start` (`{ clientId, project }` -> `{ conversation, created }`, capability `assistant.start`, scope `assistant:chat`) creates the Assistant's conversation when the Mac has none. It is signed (`CommandProof`), never queued in the outbox, and needs a live socket. A retry with the same `clientId` within ten minutes replays the first answer, so the phone keeps the key until the call succeeds. It answers `gone` only when the project is missing or not shared, `internal` when the Assistant's model is not Claude, and `unsupported_capability` on an older Mac. The Home empty state offers **Start Assistant** only when the desktop names the capability.

`assistant.clear` and `assistant.wrapup` (both `{ clientId, project }`, scope `assistant:chat`, one capability each, signed, never queued) back the composer's `/clear` and `/wrap up`. Clear answers `{ conversation, previous }`. Wrap up answers `{ state: "running" }` first; the end is the `assistant_wrapped` event (sent once, to the asking device, only when the phone names `assistant.wrapup` in `hello`) or, on a retry with the same `clientId`, `{ state: "done", conversation, previous, summary }`. The phone keeps the key until a final answer, replays it on reconnect, and shows the handoff above the new conversation. A wrap-up that ended without a handoff replays its error and keeps the old conversation. New error code `busy` (the Assistant is answering): a short message, no retry loop. `rate_limited` means 3 clears or wrap-ups per hour. The desktop does not make the old conversation read only; the phone shows only the current one and freezes it while a command runs.

`sessions.send_state` (capability, 0.15.0). The phone names it in `hello`. When the Mac holds a prompt for approval, `sessions.send` answers `held: true` and a `sendId`; the event `send_state` (`sendId`, `project`, `conversation`, `state`) says how it ended: `sent`, `denied`, `expired` or `failed`. The phone keeps a held message as "Waiting for your Mac" until then, matches by `sendId`, applies the first event and ignores repeats. On `denied`, `expired` and `failed` the text goes back to that conversation's draft (before any text already there) with a short reason, and the bubble goes. Sending again makes a new `clientId`, and a retry of a failed message older than ten minutes gets a new one too. An event for a `sendId` the phone does not know yet (the answer was lost) waits in the ledger until the retry names it. The desktop replays the ended prompts of the last 24 hours after every `hello`. After a new `epoch`, or 24 hours, an open message reads "Not sure it was sent", never sent, and only Remove is offered. A desktop without the capability sends no `sendId`: the bubble stays "Waiting for your Mac" as before. The ledger (records with their end, the ends that wait for a `sendId`, and the desktop `epoch` it belongs to) is saved in the same store as the outbox (`CachedHeldLedger`, one row per desktop, same file protection and backup rules) and loaded before the first `hello` of a launch, so a replayed `send_state` meets its record and a new `epoch` turns open records into unknown. After a restart an open message shows "Waiting for your Mac" again. Twenty-four hours count from `since`, across restarts. A record is removed once its end was shown; the text goes to the draft and the draft is written before the record is forgotten, so a crash in between shows the text again (never twice in the draft) and never loses it. Unpairing or removing a desktop clears its records (`clearOutbox`, `wipe(desktopId:)`); another desktop's stay. A missing or unreadable file is an empty ledger. The held bubbles themselves are rebuilt from the ledger.

Contracts 0.13.0 and 0.14.0 changed nothing under `src/mobile/` (board and control tools, `redact`); only 0.15.0 touched the mobile contract.

What is not in `v0.15.0`: there is no project-less desktop-wide Assistant method and `SessionItem` carries no `assistant` kind/flag, so the phone resolves the conversation per project from `projects.list` (and caches the resolved `(project, conversation)` per `desktopId`).
