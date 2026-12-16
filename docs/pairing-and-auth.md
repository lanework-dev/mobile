# Pairing and auth

Status: **stub**. Lessons taken from t3code and Monocode; the design is TBD.

- **Pairing code:** single-use, valid for 15 minutes, pins the desktop identity (Monocode).
- **Secret in the URL fragment** (`#token=...`) so it never reaches a server log or a hosted origin (t3code).
- **Device key in the Keychain** (Secure Enclave where possible); the session is bound to it.
- **Per-device revoke:** the desktop lists paired phones and can revoke each one.
- **Short-lived socket ticket:** minted over authenticated HTTP, so long-lived tokens never sit in a WebSocket URL (t3code).
- Never print tokens, pairing codes or keys.
