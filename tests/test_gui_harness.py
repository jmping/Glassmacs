"""Platform-independent regression tests for the physical Mac GUI harness.

These tests do not certify actual AppKit/Accessibility behavior; they verify
that the harness distinguishes its input routes and serializes GUI runs.
"""
import os
import runpy
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "macos-gui-acceptance"
NAMESPACE = runpy.run_path(str(SCRIPT))
Harness = NAMESPACE["Harness"]
Failure = NAMESPACE["Failure"]


class Context:
    def __init__(self):
        self.methods = []
        self.notes = []

    def method(self, description):
        self.methods.append(description)

    def note(self, description):
        self.notes.append(description)

    def expect(self, condition, message):
        if not condition:
            raise AssertionError(message)


class GUIHarnessTests(unittest.TestCase):
    @staticmethod
    def fake_harness(accessibility=True):
        harness = object.__new__(Harness)
        harness.tty = False
        harness.system_events_available = lambda: accessibility
        harness.bundle_name = lambda: "Glassmacs"
        harness.bundle_id = lambda: "org.glassmacs.test"
        return harness

    def test_dock_icon_not_found_falls_back_to_reopen_apple_event(self):
        harness = self.fake_harness()
        ctx = Context()
        commands = []

        def fake_run(command, **_options):
            commands.append(command)
            if "System Events" in " ".join(command):
                return subprocess.CompletedProcess(command, 1, "", "Dock icon not found")
            return subprocess.CompletedProcess(command, 0, "", "")

        with mock.patch.dict(Harness.reopen.__globals__, {"run": fake_run}):
            self.assertEqual(harness.reopen(ctx), "apple-event")
        self.assertEqual(len(commands), 2)
        self.assertIn("to reopen", " ".join(commands[-1]))
        self.assertTrue(any("Dock UI NOT VERIFIED" in route for route in ctx.methods))
        self.assertTrue(any("Dock icon" in note for note in ctx.notes))

    def test_successful_dock_click_does_not_send_second_event(self):
        harness = self.fake_harness()
        ctx = Context()
        commands = []

        def fake_run(command, **_options):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0, "", "")

        with mock.patch.dict(Harness.reopen.__globals__, {"run": fake_run}):
            self.assertEqual(harness.reopen(ctx), "dock")
        self.assertEqual(len(commands), 1)
        self.assertTrue(any("physical Dock icon" in route for route in ctx.methods))

    def test_no_accessibility_still_tests_reopen_apple_event(self):
        harness = self.fake_harness(accessibility=False)
        ctx = Context()
        commands = []

        def fake_run(command, **_options):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0, "", "")

        with mock.patch.dict(Harness.reopen.__globals__, {"run": fake_run}):
            self.assertEqual(harness.reopen(ctx), "apple-event")
        self.assertEqual(len(commands), 1)

    def test_second_quit_dialog_waits_for_new_helper_pid(self):
        harness = self.fake_harness()
        harness.native_quit_helper_pids = mock.Mock(
            side_effect=[[11], [11], [11, 22]])
        harness.native_quit_dialog_snapshot = mock.Mock(
            return_value=("second.txt", "0"))
        with mock.patch.object(time, "sleep"):
            document, checked = harness.wait_for_native_quit_dialog(
                100, previous_document="first.txt", previous_helper_pid=11,
                timeout=2)
        self.assertEqual((document, checked), ("second.txt", "0"))
        self.assertEqual(harness.native_quit_dialog_snapshot.call_count, 1)

    def test_first_helper_is_not_accepted_as_second_dialog(self):
        harness = self.fake_harness()
        harness.native_quit_helper_pids = lambda: [11]
        harness.native_quit_dialog_snapshot = mock.Mock(
            return_value=("first.txt", "0"))
        with mock.patch.object(time, "sleep"):
            with self.assertRaisesRegex(Failure, "previous quit helper PID"):
                harness.wait_for_native_quit_dialog(
                    100, previous_document="first.txt",
                    previous_helper_pid=11, timeout=0.02)
        harness.native_quit_dialog_snapshot.assert_not_called()

    def test_concurrent_old_and_new_helper_uses_new_dialog_pid(self):
        harness = self.fake_harness()
        harness.native_quit_helper_pids = lambda: [11, 22]
        harness.native_quit_dialog_snapshot = mock.Mock(
            side_effect=lambda pid, helper_pid: (
                ("first.txt", "0") if helper_pid == 11 else ("second.txt", "0")))
        with mock.patch.object(time, "sleep"):
            document, checked = harness.wait_for_native_quit_dialog(
                100, previous_document="first.txt",
                previous_helper_pid=11, timeout=2)
        self.assertEqual((document, checked), ("second.txt", "0"))
        harness.native_quit_dialog_snapshot.assert_called_once_with(
            100, helper_pid=22)

    def test_all_helper_pids_are_parsed_independently(self):
        harness = self.fake_harness()
        commands = []

        def fake_run(command, **_options):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0, "413\n44\n413\n", "")

        with mock.patch.dict(Harness.native_quit_helper_pids.__globals__,
                             {"run": fake_run}):
            self.assertEqual(harness.native_quit_helper_pids(), [44, 413])
        self.assertIn("matchingPIDs", " ".join(commands[0]))

    def test_native_quit_action_requires_verified_dialog(self):
        harness = self.fake_harness()
        harness.native_quit_helper_pids = lambda: [11]
        harness.native_quit_ax_action = mock.Mock(return_value={"performed": True})
        with self.assertRaisesRegex(Failure, "No Accessibility-verified"):
            harness.native_quit_checkbox(100, "button", "Save")
        harness.native_quit_ax_action.assert_not_called()

    def test_native_quit_action_targets_verified_pid_not_newest(self):
        harness = self.fake_harness()
        harness._verified_quit_helper_pid = 11
        harness.native_quit_helper_pids = lambda: [11, 22]
        harness.native_quit_ax_action = mock.Mock(
            return_value={"performed": True, "value": "0"})
        self.assertEqual(harness.native_quit_checkbox(100, "read"), "0")
        harness.native_quit_ax_action.assert_called_once_with(11, "checkbox", "read")
        self.assertEqual(harness.native_quit_checkbox(100, "button", "Save"), "clicked")
        harness.native_quit_ax_action.assert_called_with(11, "button", "Save")
        self.assertIsNone(harness._verified_quit_helper_pid)

    def test_stale_verified_quit_dialog_is_not_clicked(self):
        harness = self.fake_harness()
        harness._verified_quit_helper_pid = 11
        harness.native_quit_helper_pids = lambda: [22]
        harness.native_quit_ax_action = mock.Mock(return_value={"performed": True})
        with self.assertRaisesRegex(Failure, "no longer running"):
            harness.native_quit_checkbox(100, "button", "Don't Save")
        self.assertIsNone(harness._verified_quit_helper_pid)
        harness.native_quit_ax_action.assert_not_called()

    def test_quit_wait_records_pid_of_matching_second_dialog(self):
        harness = self.fake_harness()
        harness.native_quit_helper_pids = lambda: [11, 22]
        harness.native_quit_dialog_snapshot = mock.Mock(return_value=("second.txt", "0"))
        with mock.patch.object(time, "sleep"):
            name, checkbox = harness.wait_for_native_quit_dialog(
                100, previous_document="first.txt", previous_helper_pid=11)
        self.assertEqual((name, checkbox), ("second.txt", "0"))
        self.assertEqual(harness._verified_quit_helper_pid, 22)

    def test_close_panel_requires_verified_native_dialog(self):
        harness = self.fake_harness()
        harness.native_quit_ax_action = mock.Mock()
        with self.assertRaisesRegex(Failure, "No Accessibility-verified"):
            harness.close_native_quit_alert(100)
        harness.native_quit_ax_action.assert_not_called()

    def test_close_panel_uses_verified_helper_not_other_app(self):
        harness = self.fake_harness()
        harness._verified_quit_helper_pid = 11
        harness.native_quit_helper_pids = lambda: [11, 22]
        harness.native_quit_ax_action = mock.Mock(return_value={"performed": True})
        harness.close_native_quit_alert(100)
        harness.native_quit_ax_action.assert_called_once_with(11, "close")
        self.assertIsNone(harness._verified_quit_helper_pid)

    def test_packaged_r_smoke_is_a_separate_physical_mac_gate(self):
        entries = [entry for entry in NAMESPACE["SCENARIOS"]
                   if entry["name"] == "packaged-live-ess-r-console"]
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0]["checks"], ["R-001"])
        self.assertTrue(entries[0]["macos_only"])

    def test_packaged_r_smoke_does_not_pass_without_real_dependencies(self):
        scenario = next(entry["function"] for entry in NAMESPACE["SCENARIOS"]
                        if entry["name"] == "packaged-live-ess-r-console")
        harness = self.fake_harness()
        instance = mock.Mock()
        instance.emacs.eval.return_value = {"r": False, "ess": False}
        harness.document = lambda *_: Path("/tmp/only-a-test.R")
        harness.new_home = lambda _name: Path("/tmp/only-a-test-home")
        harness.launch = lambda *_args, **_kw: instance
        ctx = Context()
        ctx.harness = harness
        ctx.ready = lambda _instance: None
        with self.assertRaises(NAMESPACE["NotRun"]):
            scenario(ctx)
        instance.emacs.eval.assert_called_once()
        instance.kill_quietly.assert_not_called()

    def test_user_init_traps_are_confined_to_disposable_home(self):
        scenario = next(entry["function"] for entry in NAMESPACE["SCENARIOS"]
                        if entry["name"] == "user-emacs-init-is-not-loaded")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            harness = self.fake_harness()
            harness.work = root
            harness.app = root / "Glassmacs.app"
            instance = mock.Mock()
            instance.emacs.eval.return_value = {
                "init": False, "program": str(root / "Glassmacs.app"
                                               / "Contents/MacOS/Emacs")}
            settings = []

            def home_for(_name):
                home = root / "home-trap"
                home.mkdir()
                return home

            def launch(home, env=None):
                settings.append((home, env))
                return instance

            harness.new_home = home_for
            harness.launch = launch
            ctx = Context()
            ctx.harness = harness
            ctx.ready = lambda _instance: None
            scenario(ctx)
            self.assertEqual(len(settings), 1)
            isolated = root / "home-trap/ordinary-emacs-home"
            self.assertEqual(settings[0][1]["HOME"], str(isolated))
            self.assertEqual(settings[0][1]["XDG_CONFIG_HOME"],
                             str(isolated / ".config"))
            for file in (isolated / ".emacs.d/init.el",
                         isolated / ".emacs.d/early-init.el",
                         isolated / ".config/emacs/init.el",
                         isolated / ".config/emacs/early-init.el"):
                self.assertTrue(file.is_file())
                self.assertIn("write-region", file.read_text())
            self.assertFalse((root / "user-init-was-loaded").exists())
            instance.quit.assert_called_once()

    def test_gui_run_lock_refuses_concurrent_scenario_processes(self):
        acquire = NAMESPACE["acquire_gui_run_lock"]
        with tempfile.TemporaryDirectory() as directory:
            with mock.patch("tempfile.gettempdir", return_value=directory):
                descriptor = acquire()
                try:
                    with self.assertRaisesRegex(Failure, "run candidate scenarios sequentially"):
                        acquire()
                finally:
                    os.close(descriptor)


if __name__ == "__main__":
    unittest.main()
