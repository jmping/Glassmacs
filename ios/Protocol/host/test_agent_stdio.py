import io
import json
import unittest
from agent_stdio import OfflineAgent, MAX_FRAME, run


class OfflineHostTests(unittest.TestCase):
    def setUp(self):
        self.agent = OfflineAgent()

    def exchange(self, records):
        source = io.StringIO("".join(json.dumps(x) + "\n" for x in records))
        destination = io.StringIO()
        self.assertEqual(run(source, destination, self.agent), 0)
        return [json.loads(s) for s in destination.getvalue().splitlines()]

    def test_handshake_cannot_advertise_execution(self):
        response = self.exchange([{"kind": "hello", "protocol_major": 0}])[0]
        self.assertEqual(response["kind"], "hello")
        self.assertFalse(response["execution_enabled"])
        self.assertNotIn("execute-r", response["capabilities"])

    def test_wrong_version_and_extra_fields_fail_closed(self):
        answers = self.exchange([
            {"kind": "hello", "protocol_major": 1},
            {"kind": "hello", "protocol_major": 0, "extra": "bad"},
            {"kind": "hello", "protocol_major": True},
            [],
        ])
        self.assertTrue(all(x["kind"] == "error" for x in answers))

    def test_session_list_does_not_claim_live_r(self):
        session = self.exchange([{"kind": "list-sessions"}])[0]["sessions"][0]
        self.assertEqual(session["state"], "offline-test-only")

    def test_unimplemented_execution_rejected_without_enqueue(self):
        request = {"kind": "submit"}
        self.assertEqual(self.exchange([request])[0]["kind"], "error")
        self.assertFalse(self.agent.model.commands)

    def test_overlarge_payload_does_not_break_next_request(self):
        source = io.StringIO('{"junk":"' + ("a" * MAX_FRAME) + '"}\n' +
                             '{"kind":"hello","protocol_major":0}\n')
        output = io.StringIO()
        run(source, output, self.agent)
        answers = [json.loads(s) for s in output.getvalue().splitlines()]
        self.assertEqual([x["kind"] for x in answers], ["error", "hello"])

    def test_input_is_never_executed(self):
        messages = [
            {"kind": "eval", "source": "__import__('os').system('true')"},
            {"kind": "submit", "payload_utf8": "system('true')"},
        ]
        self.assertTrue(all(x["kind"] == "error" for x in self.exchange(messages)))
        self.assertEqual(self.agent.model.commands, {})


if __name__ == "__main__":
    unittest.main()
