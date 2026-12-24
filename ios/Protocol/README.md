# Glassmacs Mobile Protocol v0 (experimental)

This is a **transport-neutral, offline-tested contract**, not a deployed network service. It gives iOS and a future user-managed host agent a shared vocabulary without changing Emacs, ESS, or the desktop execution queue.

## Core decisions

- Source location, source **byte revision**, and R execution target have independent identities. A matching path does not establish byte equality.
- Each command has a stable UUID, exact source SHA-256, explicit operation and target *session incarnation*. A submission request may include source content; submitted text is never inferred from unsynchronized cloud storage.
- Acknowledgement is not execution success. States `accepted`, `queued`, `running`, `prompt-returned`, `succeeded`, `failed`, `uncertain`, and `cancelled` are distinguished. Ordinary ESS prompt return **cannot** assert success.
- A retry of the same UUID with identical payload returns the original acknowledgement. A changed payload under the same ID is rejected. Deduplication is scoped to the agent store; after a storage failure, outcome is **uncertain**, never automatically replayed.
- Console events have monotonically increasing cursors within a session incarnation. Missing history produces an explicit **gap** rather than fabricated continuity.
- Cloud document conflict detection compares the **observed base revision**, not the filename. Saving the same bytes twice is a no-op. Concurrent edits yield a conflict copy; no silent overwrite.
- No public API listener, inbound network server, authentication system, encrypted storage, SFTP client, R code execution or mobile UI exists in this slice. These require separate security and physical-device acceptance.

`schema/session-v0.schema.json` documents the on-wire envelope and types. `host/protocol.py` is a standard-library-only deterministic in-memory state machine and **not** an R or ESS process manager. Tests deliberately exercise restarts, duplicate submissions, truncated event history and wrong-session routing. The module does not run project source and has no shell invocation.

## Compatibility and extension

The initial handshake advertises protocol version 0 and explicit capability flags. An iOS client must refuse unsupported operations or incompatible major versions; unknown fields may be ignored only for read-only metadata, not command authorization or semantics. New features must be opt-in. Source snapshot contents, stdout, plots and errors must not be sent to external telemetry.

Before introducing an SSH tunnel or host agent, review the user-owned trust boundary, SSH key verification, secure-pairing design, local app permissions, schema/size limits and durable deduplication store. A local test harness is not a production service.
