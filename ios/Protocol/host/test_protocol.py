import json
from pathlib import Path
import unittest
from hashlib import sha256
from uuid import uuid4
from protocol import (AgentModel, ExecutionTarget, Submission, SourceReference,
                      ProtocolError, compare_save, submission_from_wire, submission_to_wire)


def mk(agent, raw=b"x <- 42\n", session="R1", incarnation="run-a", request_id=None):
    target = ExecutionTarget(agent.host_id, session, incarnation)
    source = SourceReference("files", "project/x.R", "rev-1", sha256(raw).hexdigest())
    return Submission(request_id or str(uuid4()), source, target, "buffer", raw, sha256(raw).hexdigest())


class ProtocolModelTests(unittest.TestCase):
    def setUp(self):
        self.agent = AgentModel("mac-a")
        self.agent.start_session("R1", "run-a")


    def test_shared_swift_python_wire_fixture(self):
        path = Path(__file__).resolve().parents[1] / "fixtures" / "submit-buffer-v0.json"
        raw = json.loads(path.read_text(encoding="utf-8"))
        submission = submission_from_wire(raw)
        self.assertEqual(submission_to_wire(submission), raw)
        self.assertEqual(self.agent.submit(submission), "accepted")
        self.assertEqual(self.agent.submit(submission), "accepted")
        self.assertRaises(ProtocolError, submission_from_wire, dict(raw, extra=True))
        self.assertRaises(ProtocolError, submission_from_wire, dict(raw, kind="bad"))
        self.assertRaises(ProtocolError, submission_from_wire,
                          dict(raw, payload_utf8="different"))
        self.assertRaises(ProtocolError, submission_from_wire,
                          dict(raw, target={"host_id": "mac-a", "session_id": "R1"}))

    def test_replay_is_idempotent(self):
        submission = mk(self.agent)
        self.assertEqual(self.agent.submit(submission), "accepted")
        self.assertEqual(self.agent.submit(submission), "accepted")
        self.assertEqual(len(self.agent.sessions["R1"].events), 2)
        self.assertRaises(ProtocolError, self.agent.submit,
                          mk(self.agent, b"x <- 7", request_id=submission.request_id))

    def test_wrong_target_or_stale_session_rejected(self):
        self.assertRaises(ProtocolError, self.agent.submit, mk(self.agent, session="R2"))
        self.assertRaises(ProtocolError, self.agent.submit,
                          Submission(str(uuid4()), mk(self.agent).source,
                                     ExecutionTarget("other-host", "R1", "run-a"),
                                     "buffer", b"x <- 42\n", sha256(b"x <- 42\n").hexdigest()))
        self.agent.start_session("R1", "run-b")
        self.assertRaises(ProtocolError, self.agent.submit, mk(self.agent))

    def test_prompt_is_never_success(self):
        sub = mk(self.agent)
        self.agent.submit(sub)
        self.agent.mark_prompt_returned(sub.request_id)
        self.assertEqual(self.agent.commands[sub.request_id][1], "prompt-returned")
        self.assertRaises(ProtocolError, self.agent.mark_result,
                          sub.request_id, "succeeded")
        self.assertEqual(self.agent.mark_result(
            sub.request_id, "uncertain"), "uncertain")

    def test_old_incarnation_outcome_becomes_uncertain(self):
        sub = mk(self.agent)
        self.agent.submit(sub)
        self.agent.start_session("R1", "run-b")
        self.assertEqual(self.agent.commands[sub.request_id][1], "uncertain")

    def test_event_cursor_replay_gap_is_explicit(self):
        s = self.agent.sessions["R1"]
        s.max_events = 3
        for _ in range(6):
            s.emit("output")
        self.assertEqual(s.since(0)["kind"], "gap")
        self.assertEqual(s.since(6)["kind"], "events")
        self.assertRaises(ProtocolError, s.since, -1)

    def test_hash_mismatch_and_payload_bounds(self):
        raw = b"1 + 1"
        self.assertRaises(ProtocolError, Submission,
                          str(uuid4()), mk(self.agent).source,
                          self.agent.sessions["R1"].target, "buffer", raw, sha256(raw).hexdigest())
        huge = b"a" * 1_000_001
        self.assertRaises(ProtocolError, mk, self.agent, huge)

    def test_selection_tracks_entire_source_and_payload_independently(self):
        whole = b"x <- 42\nprint(x)\n"
        selected = b"print(x)\n"
        source = SourceReference("files", "project/x.R", "rev-1", sha256(whole).hexdigest())
        sub = Submission(str(uuid4()), source, self.agent.sessions["R1"].target,
                         "selection", selected, sha256(selected).hexdigest())
        self.assertEqual(self.agent.submit(sub), "accepted")
        self.assertRaises(ProtocolError, Submission, str(uuid4()), source,
                          self.agent.sessions["R1"].target, "buffer", selected,
                          sha256(selected).hexdigest())

    def test_reject_invalid_utf8(self):
        payload = bytes([0xff])
        source = SourceReference("files", "project/x.R", "rev-1",
                                 sha256(payload).hexdigest())
        self.assertRaises(ProtocolError, Submission, str(uuid4()), source,
                          self.agent.sessions["R1"].target, "buffer", payload,
                          sha256(payload).hexdigest())

    def test_save_compare_without_overwrite(self):
        h = lambda b: sha256(b).hexdigest()
        self.assertEqual(compare_save(h(b"a"), h(b"a"), h(b"b")), "write")
        self.assertEqual(compare_save(h(b"a"), h(b"b"), h(b"c")), "conflict")
        self.assertEqual(compare_save(h(b"a"), h(b"b"), h(b"b")), "unchanged")
        self.assertRaises(ProtocolError, compare_save, "bad", h(b"b"), h(b"b"))


if __name__ == "__main__":
    unittest.main()
