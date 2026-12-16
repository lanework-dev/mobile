# Protocol

Status: **TBD**. Nothing here is final until the types exist in `github.com/lanework-dev/contracts`; the Swift models in `LaneworkProtocol` mirror them.

## Versioning

TBD. Intended: a protocol version number in the handshake, plus capability negotiation instead of version parity, so an older desktop and a newer phone (or the reverse) degrade instead of failing.

## Capabilities

TBD. The desktop advertises what it supports; the phone hides features it cannot use.

## v1 scope

All TBD until contracts exist.

- Sessions list and live transcript (TBD)
- Send a message (TBD, with an idempotency key)
- Stop a turn (TBD)
- Answer permission prompts (TBD: request id, exact preview text, allow once, allow for the session, deny)
- Assistant chat (TBD)
- Board, read-only (TBD)

Deferred: diffs, terminal, files, voice, widgets and Live Activities, iPad split view.
