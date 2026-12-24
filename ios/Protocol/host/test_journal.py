import tempfile
import unittest
from pathlib import Path
from hashlib import sha256
from uuid import uuid4
from journal import CommandJournal
from protocol import ExecutionTarget, SourceReference, Submission, ProtocolError


def submission(raw=b"x <- 42\n", rid=None):
    digest = sha256(raw).hexdigest()
    return Submission(
        rid or str(uuid4()), SourceReference("files", "document.R", "version-1", digest),
        ExecutionTarget("host-a", "R1", "incarnation-1"), "buffer", raw, digest)


class DurableJournalTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = str(Path(self.temp.name) / "commands.db")

    def tearDown(self):
        self.temp.cleanup()

    def test_restart_never_replays_accepted_or_running(self):
        cmd = submission()
        with CommandJournal(self.path) as journal:
            self.assertEqual(journal.receive(cmd), "accepted")
            self.assertEqual(journal.transition(cmd.request_id, "running"), "running")
        with CommandJournal(self.path) as journal:
            self.assertEqual(journal.reconcile_restart(), 1)
            self.assertEqual(journal.state(cmd.request_id), "uncertain")
            self.assertEqual(journal.receive(cmd), "uncertain")
            self.assertEqual(journal.reconcile_restart(), 0)

    def test_duplicate_uuid_changed_payload_rejected_after_restart(self):
        rid = str(uuid4())
        with CommandJournal(self.path) as journal:
            journal.receive(submission(rid=rid))
        with CommandJournal(self.path) as journal:
            self.assertRaises(ProtocolError, journal.receive, submission(b"x <- 8", rid=rid))
            self.assertEqual(journal.state(rid), "accepted")

    def test_prompt_return_is_not_success(self):
        cmd = submission()
        with CommandJournal(self.path) as journal:
            journal.receive(cmd)
            journal.transition(cmd.request_id, "prompt-returned")
            self.assertRaises(ProtocolError, journal.transition, cmd.request_id, "succeeded")
            self.assertEqual(journal.transition(cmd.request_id, "uncertain"), "uncertain")

    def test_success_requires_verified_evidence(self):
        cmd = submission()
        with CommandJournal(self.path) as journal:
            journal.receive(cmd)
            self.assertEqual(journal.transition(cmd.request_id, "succeeded", verified=True), "succeeded")
            self.assertRaises(ProtocolError, journal.transition, cmd.request_id, "running")

    def test_journal_capacity_fail_closed(self):
        with CommandJournal(self.path, max_requests=1) as journal:
            first = submission()
            journal.receive(first)
            self.assertEqual(journal.receive(first), "accepted")
            self.assertRaises(ProtocolError, journal.receive, submission())

    def test_event_replay_has_monotone_ids(self):
        one, two = submission(), submission()
        with CommandJournal(self.path) as journal:
            journal.receive(one)
            journal.receive(two)
            first = journal.events_since("incarnation-1", 0)
            self.assertEqual([x["cursor"] for x in first["items"]], [1, 2])
            self.assertEqual([x["request_id"] for x in first["items"]],
                             [one.request_id, two.request_id])
            self.assertEqual(len(journal.events_since("unrelated", 0)["items"]), 0)


if __name__ == "__main__":
    unittest.main()
