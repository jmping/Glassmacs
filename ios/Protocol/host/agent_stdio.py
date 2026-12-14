"""Experimental Glassmacs host stdin/stdout adapter.

NO R execution, no filesystem writes, no network listener and no persistence.
The caller must authenticate/authorize before using any future production host.
This standalone process only validates framing and exercises the in-memory
protocol state machine. Do NOT expose to an unauthenticated SSH command.
"""
from __future__ import annotations

import json
import sys
import uuid
from typing import TextIO

from protocol import AgentModel, ProtocolError, submission_from_wire

MAX_FRAME = 1_100_000
MAX_RESPONSE = 16_384


def _bounded_json(record: str) -> dict:
    if len(record.encode("utf-8")) > MAX_FRAME:
        raise ProtocolError("frame too large")
    try:
        value = json.loads(record)
    except (ValueError, UnicodeError) as exc:
        raise ProtocolError("invalid JSON frame") from exc
    if not isinstance(value, dict):
        raise ProtocolError("expected JSON object")
    return value


def _strict(value: dict, keys: set[str]) -> None:
    if set(value) != keys:
        raise ProtocolError("unknown or missing frame fields")


class OfflineAgent:
    """In-memory fixture backend. Sessions cannot be reattached across restart."""

    def __init__(self, host_id: str = "test-host") -> None:
        self.model = AgentModel(host_id)
        self.model.start_session("test-r", "test-incarnation")
        self._request_count = 0

    def process(self, envelope: dict) -> dict:
        kind = envelope.get("kind")
        if kind == "hello":
            _strict(envelope, {"kind", "protocol_major"})
            if type(envelope["protocol_major"]) is not int or envelope["protocol_major"] != 0:
                raise ProtocolError("incompatible protocol major")
            return {"kind": "hello", **self.model.handshake(), "execution_enabled": False}
        if kind == "list-sessions":
            _strict(envelope, {"kind"})
            return {
                "kind": "sessions",
                "sessions": [
                    {"host_id": session.target.host_id,
                     "session_id": session.target.session_id,
                     "incarnation": session.target.incarnation,
                     "state": "offline-test-only"}
                    for session in self.model.sessions.values()
                ]
            }
        if kind == "submit":
            submission = submission_from_wire(envelope)
            # Intentionally reject commands despite valid framing: this
            # spike must never be mistaken for an R execution backend.
            raise ProtocolError(
                "execution disabled: no authenticated, authorized R backend")
        raise ProtocolError("unsupported frame kind")


def run(stdin: TextIO, stdout: TextIO, agent: OfflineAgent) -> int:
    """One request per line; no shell, eval, stderr leaks or automatic replay."""
    for raw in stdin:
        try:
            if len(raw.encode("utf-8")) > MAX_FRAME:
                raise ProtocolError("frame too large")
            record = _bounded_json(raw)
            response = agent.process(record)
        except (ProtocolError, UnicodeError, TypeError, ValueError):
            response = {"kind": "error", "code": "invalid-or-unavailable"}
        encoded = json.dumps(response, separators=(",", ":"), ensure_ascii=True)
        if len(encoded.encode("utf-8")) > MAX_RESPONSE:
            encoded = '{"kind":"error","code":"response-too-large"}'
        stdout.write(encoded + "\n")
        stdout.flush()
    return 0


def main() -> int:
    # Refuse interactive input so this isn't accidentally used as an R shell.
    if sys.stdin.isatty():
        sys.stderr.write("Glassmacs offline contract agent requires framed stdin.\n")
        return 2
    return run(sys.stdin, sys.stdout, OfflineAgent())


if __name__ == "__main__":
    raise SystemExit(main())
