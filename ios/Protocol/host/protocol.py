"""Deterministic Glassmacs protocol v0 model; NO R execution, no sockets.

This module is purposely standard-library only and has no shell/SSH capability.
It models the invariants a future authenticated host agent must preserve.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from collections import deque
from hashlib import sha256
import re
import uuid


class ProtocolError(ValueError):
    """An invalid operation must not produce a side effect."""


@dataclass(frozen=True)
class SourceReference:
    provider: str
    document_id: str
    revision: str
    sha256_hex: str

    def __post_init__(self):
        fields = ((self.provider, 100), (self.document_id, 1024),
                  (self.revision, 256))
        if not all(isinstance(name, str) and name and len(name.encode("utf-8")) <= bound
                   and not any(ord(c) < 32 or ord(c) == 127 for c in name)
                   for name, bound in fields):
            raise ProtocolError("invalid source identity")
        if not isinstance(self.sha256_hex, str) or not re.fullmatch(r"[0-9a-f]{64}", self.sha256_hex):
            raise ProtocolError("invalid source hash")


@dataclass(frozen=True)
class ExecutionTarget:
    host_id: str
    session_id: str
    incarnation: str

    def __post_init__(self):
        if not all(isinstance(name, str) and name and len(name.encode("utf-8")) <= 256
                   and not any(ord(c) < 32 or ord(c) == 127 for c in name)
                   for name in (self.host_id, self.session_id, self.incarnation)):
            raise ProtocolError("invalid execution identity")


@dataclass(frozen=True)
class Submission:
    request_id: str
    source: SourceReference
    target: ExecutionTarget
    operation: str
    payload: bytes
    payload_sha256_hex: str

    def __post_init__(self):
        try:
            if not isinstance(self.request_id, str):
                raise ValueError("request_id must be text")
            u = uuid.UUID(self.request_id)
        except (ValueError, AttributeError, TypeError) as exc:
            raise ProtocolError("request_id must be UUID") from exc
        if str(u) != self.request_id:
            raise ProtocolError("request_id must be canonical UUID")
        if self.operation not in ("line", "selection", "paragraph", "buffer"):
            raise ProtocolError("unsupported operation")
        if not isinstance(self.payload, bytes) or len(self.payload) > 1_000_000:
            raise ProtocolError("invalid or excessive source payload")
        if not isinstance(self.payload_sha256_hex, str) or not re.fullmatch(r"[0-9a-f]{64}", self.payload_sha256_hex):
            raise ProtocolError("invalid payload digest")
        if sha256(self.payload).hexdigest() != self.payload_sha256_hex:
            raise ProtocolError("payload bytes do not match declared digest")
        if self.operation == "buffer" and self.source.sha256_hex != self.payload_sha256_hex:
            raise ProtocolError("buffer execution must match exact source revision")
        try:
            self.payload.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise ProtocolError("payload must be UTF-8 source") from exc


@dataclass
class Event:
    cursor: int
    kind: str
    request_id: str | None = None
    detail: str | None = None


@dataclass
class Session:
    target: ExecutionTarget
    max_events: int = 256
    events: deque[Event] = field(default_factory=deque)
    next_cursor: int = 1

    def emit(self, kind: str, request_id: str | None = None, detail: str | None = None):
        event = Event(self.next_cursor, kind, request_id, detail)
        self.next_cursor += 1
        self.events.append(event)
        while len(self.events) > self.max_events:
            self.events.popleft()
        return event

    def since(self, cursor: int):
        if not isinstance(cursor, int) or cursor < 0:
            raise ProtocolError("invalid cursor")
        oldest = self.events[0].cursor if self.events else self.next_cursor
        if cursor < oldest - 1:
            return {"kind": "gap", "oldest": oldest, "next_cursor": self.next_cursor}
        return {"kind": "events", "items": [e for e in self.events if e.cursor > cursor],
                "next_cursor": self.next_cursor}


class AgentModel:
    """Test-only host protocol state with scoped, bounded deduplication."""

    def __init__(self, host_id: str):
        if not host_id:
            raise ProtocolError("host identity required")
        self.host_id = host_id
        self.sessions: dict[str, Session] = {}
        self.commands: dict[str, tuple[Submission, str]] = {}

    def start_session(self, session_id: str, incarnation: str):
        target = ExecutionTarget(self.host_id, session_id, incarnation)
        old = self.sessions.get(session_id)
        if old and old.target.incarnation == incarnation:
            raise ProtocolError("session incarnation already exists")
        session = Session(target)
        self.sessions[session_id] = session
        # Never reattribute an old command to a new process incarnation.
        for key, (submission, state) in list(self.commands.items()):
            if submission.target.session_id == session_id and state not in (
                "succeeded", "failed", "cancelled", "uncertain"):
                self.commands[key] = (submission, "uncertain")
        session.emit("session-started")
        return target

    def handshake(self):
        return {"protocol_major": 0, "protocol_minor": 1,
                "capabilities": ["list-sessions", "submit-idempotent",
                                 "events-bounded", "session-incarnation"]}

    def submit(self, submission: Submission):
        if submission.target.host_id != self.host_id:
            raise ProtocolError("wrong host")
        session = self.sessions.get(submission.target.session_id)
        if not session or session.target != submission.target:
            raise ProtocolError("stale or wrong session incarnation")
        old = self.commands.get(submission.request_id)
        if old:
            if old[0] != submission:
                raise ProtocolError("request UUID reused with different payload")
            return old[1]
        self.commands[submission.request_id] = (submission, "accepted")
        session.emit("command-accepted", submission.request_id)
        return "accepted"

    def mark_prompt_returned(self, request_id: str):
        command = self.commands.get(request_id)
        if not command:
            raise ProtocolError("unknown request")
        submission, old_state = command
        if old_state not in ("accepted", "queued", "running"):
            raise ProtocolError("invalid command transition")
        self.commands[request_id] = (submission, "prompt-returned")
        self.sessions[submission.target.session_id].emit("prompt-returned", request_id)
        return "prompt-returned"

    def mark_result(self, request_id: str, state: str, verified: bool = False):
        if state not in ("succeeded", "failed", "cancelled", "uncertain"):
            raise ProtocolError("invalid terminal command state")
        command = self.commands.get(request_id)
        if not command:
            raise ProtocolError("unknown request")
        submission, prior = command
        if prior in ("succeeded", "failed", "cancelled", "uncertain"):
            raise ProtocolError("already terminal")
        if state == "succeeded" and not verified:
            raise ProtocolError("success requires positive backend evidence")
        self.commands[request_id] = (submission, state)
        session = self.sessions.get(submission.target.session_id)
        if session and session.target == submission.target:
            session.emit("command-" + state, request_id)
        return state


def compare_save(base_sha256: str, current_sha256: str, new_sha256: str) -> str:
    """Decide one versioned save without touching provider-managed bytes."""
    for digest in (base_sha256, current_sha256, new_sha256):
        if not re.fullmatch("[0-9a-f]{64}", digest):
            raise ProtocolError("bad document revision")
    if current_sha256 == new_sha256:
        return "unchanged"
    if base_sha256 != current_sha256:
        return "conflict"
    return "write"


def _strict_fields(value, required: set[str]):
    if not isinstance(value, dict) or set(value) != required:
        raise ProtocolError("unexpected or missing authorized fields")


def submission_from_wire(envelope: dict) -> Submission:
    """Decode one v0 command without evaluating or dispatching it.

    A future SSH-backed entry point must authenticate the calling user and
    authorize the target independently before invoking AgentModel.submit.
    """
    _strict_fields(envelope, {"kind", "request_id", "source", "target",
                              "operation", "payload_utf8", "payload_sha256_hex"})
    if envelope["kind"] != "submit":
        raise ProtocolError("unsupported envelope")
    _strict_fields(envelope["source"],
                   {"provider", "document_id", "revision", "sha256_hex"})
    _strict_fields(envelope["target"],
                   {"host_id", "session_id", "incarnation"})
    payload = envelope["payload_utf8"]
    if not isinstance(payload, str):
        raise ProtocolError("source payload must be Unicode text")
    try:
        raw = payload.encode("utf-8")
    except UnicodeEncodeError as exc:
        raise ProtocolError("source payload cannot be encoded as UTF-8") from exc
    source = SourceReference(**envelope["source"])
    target = ExecutionTarget(**envelope["target"])
    return Submission(envelope["request_id"], source, target,
                      envelope["operation"], raw,
                      envelope["payload_sha256_hex"])


def submission_to_wire(submission: Submission) -> dict:
    """Create the exact typed JSON envelope; caller supplies transport."""
    return {
        "kind": "submit",
        "request_id": submission.request_id,
        "source": {"provider": submission.source.provider,
                   "document_id": submission.source.document_id,
                   "revision": submission.source.revision,
                   "sha256_hex": submission.source.sha256_hex},
        "target": {"host_id": submission.target.host_id,
                   "session_id": submission.target.session_id,
                   "incarnation": submission.target.incarnation},
        "operation": submission.operation,
        "payload_utf8": submission.payload.decode("utf-8"),
        "payload_sha256_hex": submission.payload_sha256_hex,
    }

