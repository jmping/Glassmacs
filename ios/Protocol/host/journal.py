"""Persistent *protocol evidence* journal; no R or external process execution.

SQLite WAL persists the immutable request identity before acknowledgement,
and records command lifecycle states. After a host restart, unresolved
commands become uncertain. Running R work is NOT preserved or restarted.
A future authenticated SSH adapter must authorize the caller before calling
this module; filesystem permissions alone are not an access-control API.
"""
from __future__ import annotations

import json
import os
import sqlite3
from dataclasses import dataclass
from pathlib import Path

from protocol import ProtocolError, Submission, submission_to_wire

TERMINAL = frozenset(("succeeded", "failed", "cancelled", "uncertain"))
ALLOWED = frozenset(("accepted", "queued", "running", "prompt-returned", *TERMINAL))


@dataclass(frozen=True)
class JournalRecord:
    request_id: str
    incarnation: str
    state: str
    payload: dict


class CommandJournal:
    def __init__(self, path: str, *, max_requests: int = 100_000):
        if max_requests < 1:
            raise ProtocolError("invalid journal capacity")
        self.path = path
        self.max_requests = max_requests
        self.connection = sqlite3.connect(path, timeout=5, isolation_level=None)
        self.connection.execute("PRAGMA journal_mode=WAL")
        self.connection.execute("PRAGMA synchronous=FULL")
        self.connection.execute("""
            CREATE TABLE IF NOT EXISTS commands (
                request_id TEXT PRIMARY KEY,
                incarnation TEXT NOT NULL,
                state TEXT NOT NULL,
                payload TEXT NOT NULL
            )""")
        self.connection.execute("""
            CREATE TABLE IF NOT EXISTS events (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                incarnation TEXT NOT NULL,
                request_id TEXT NOT NULL,
                state TEXT NOT NULL
            )""")

    def close(self):
        self.connection.close()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def _row(self, request_id):
        return self.connection.execute(
            "SELECT incarnation, state, payload FROM commands WHERE request_id=?",
            (request_id,)).fetchone()

    def receive(self, submission: Submission) -> str:
        """Commit to disk before acknowledging; identical retries read old state."""
        wire = submission_to_wire(submission)
        encoded = json.dumps(wire, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
        if len(encoded.encode("utf-8")) > 1_100_000:
            raise ProtocolError("journal payload oversized")
        try:
            self.connection.execute("BEGIN IMMEDIATE")
            previous = self._row(submission.request_id)
            if previous is not None:
                if previous[2] != encoded:
                    raise ProtocolError("request identifier reused for changed bytes")
                self.connection.execute("COMMIT")
                return previous[1]
            count = self.connection.execute("SELECT COUNT(*) FROM commands").fetchone()[0]
            if count >= self.max_requests:
                raise ProtocolError("journal full: reject rather than lose deduplication")
            self.connection.execute(
                "INSERT INTO commands(request_id,incarnation,state,payload) VALUES(?,?,?,?)",
                (submission.request_id, submission.target.incarnation, "accepted", encoded))
            self.connection.execute(
                "INSERT INTO events(incarnation,request_id,state) VALUES(?,?,?)",
                (submission.target.incarnation, submission.request_id, "accepted"))
            self.connection.execute("COMMIT")
            return "accepted"
        except Exception:
            self.connection.execute("ROLLBACK")
            raise

    def state(self, request_id: str) -> str | None:
        row = self._row(request_id)
        return row[1] if row else None

    def transition(self, request_id: str, new_state: str, *, verified=False) -> str:
        """Do not infer success from R's prompt or an ambiguous disconnect."""
        if new_state not in ALLOWED or new_state == "accepted":
            raise ProtocolError("invalid state")
        if new_state == "succeeded" and not verified:
            raise ProtocolError("success requires positive execution evidence")
        try:
            self.connection.execute("BEGIN IMMEDIATE")
            row = self._row(request_id)
            if row is None or row[1] in TERMINAL:
                raise ProtocolError("request absent or already terminal")
            if new_state not in TERMINAL and (
                (row[1] == "prompt-returned")
                or (row[1] == "running" and new_state not in ("prompt-returned",))
                or (row[1] == "queued" and new_state not in ("running",))
                or (row[1] == "accepted" and new_state not in ("queued", "running", "prompt-returned"))
            ):
                raise ProtocolError("backwards command transition")
            self.connection.execute(
                "UPDATE commands SET state=? WHERE request_id=?", (new_state, request_id))
            self.connection.execute(
                "INSERT INTO events(incarnation,request_id,state) VALUES(?,?,?)",
                (row[0], request_id, new_state))
            self.connection.execute("COMMIT")
            return new_state
        except Exception:
            self.connection.execute("ROLLBACK")
            raise

    def reconcile_restart(self):
        """Conservatively declare all nonterminal work uncertain after restart."""
        try:
            self.connection.execute("BEGIN IMMEDIATE")
            rows = self.connection.execute(
                "SELECT request_id,incarnation FROM commands WHERE state NOT IN "
                "('succeeded','failed','cancelled','uncertain')").fetchall()
            for request_id, incarnation in rows:
                self.connection.execute(
                    "UPDATE commands SET state='uncertain' WHERE request_id=?", (request_id,))
                self.connection.execute(
                    "INSERT INTO events(incarnation,request_id,state) VALUES(?,?,'uncertain')",
                    (incarnation, request_id))
            self.connection.execute("COMMIT")
            return len(rows)
        except Exception:
            self.connection.execute("ROLLBACK")
            raise

    def events_since(self, incarnation: str, cursor: int, limit: int = 100):
        if type(cursor) is not int or cursor < 0 or not 1 <= limit <= 1000:
            raise ProtocolError("invalid replay bounds")
        earliest = self.connection.execute(
            "SELECT MIN(seq) FROM events WHERE incarnation=?", (incarnation,)).fetchone()[0]
        if earliest is not None and cursor < earliest - 1:
            return {"kind": "gap", "oldest": earliest}
        values = self.connection.execute(
            "SELECT seq,request_id,state FROM events "
            "WHERE incarnation=? AND seq>? ORDER BY seq LIMIT ?", (incarnation, cursor, limit)).fetchall()
        return {"kind": "events",
                "items": [{"cursor": seq, "request_id": rid, "state": state}
                          for seq, rid, state in values]}
