"""Offline simulator guard tests. No Xcode or simulator process runs."""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import ready


class GuardTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        for change in (patch.object(ready, "LOCK", self.root / "startup.lock"),
                       patch.dict(os.environ, FACTORY_LOCK_HEAVY="test", SIMULATOR_ALLOW_THIRD="")):
            change.start()
            self.addCleanup(change.stop)

    def test_idle_uses_last_interval(self):
        with patch.object(ready, "read", return_value="us sy id 1m 5m 15m\n30 15 55 30 20 10\n80 20 0 42 21 5"):
            self.assertEqual(ready.idle_percent(), 0)
        with patch.object(ready, "read", return_value="20 10 70 1 1 1"), self.assertRaises(RuntimeError):
            ready.idle_percent()

    def test_process_families_stay_separate(self):
        table = ("10 1 1.0 launchd_sim     \n12 10 3.0 SpringBoard\n13 12 4.0 Nested Helper\n"
                 "20 1 1.0 launchd_sim\n21 20 93.0 PosterBoard\n30 1 75.0 Compiler")
        with patch.object(ready, "read", return_value=table):
            self.assertEqual(ready.simulator_loads(), {"10": 8, "20": 94})

    def test_busy_host_or_busy_target_resets_streak(self):
        with patch.object(ready, "idle_percent", side_effect=[61, 40, 4, 71, 72, 81, 80, 80]) as idle, \
                patch.object(ready, "simulator_loads", side_effect=[{"10": v} for v in (0,0,0,1,150,2,0,0)]):
            ready.wait_quiet(float("inf"), "10")
            self.assertEqual(idle.call_count, 8)

    def test_third_needs_opt_in_and_fourth_always_stops(self):
        with patch.object(ready, "idle_percent", return_value=90), \
                patch.object(ready, "simulator_loads", return_value={"10": 4, "20": 5}) as loads:
            with self.assertRaisesRegex(RuntimeError, "2 simulators"):
                ready.wait_quiet(float("inf"))
            ready.wait_quiet(float("inf"), "10")  # Reuse needs no extra slot.
            os.environ["SIMULATOR_ALLOW_THIRD"] = "1"
            ready.wait_quiet(float("inf"))
            loads.return_value["30"] = 0
            with self.assertRaisesRegex(RuntimeError, "3 simulators"):
                ready.wait_quiet(float("inf"))

    def test_busy_sibling_prevents_another_start(self):
        with patch.object(ready, "idle_percent", return_value=80), \
                patch.object(ready, "simulator_loads", return_value={"10": 120}), \
                patch.object(ready.time, "monotonic", side_effect=[0,0,121]), \
                self.assertRaisesRegex(RuntimeError, "busy"):
            ready.wait_quiet(float("inf"))

    def test_timeout_while_another_process_holds_lock(self):
        with ready.LOCK.open("a") as other, patch.object(ready, "choose") as choose, \
                patch.object(ready.time, "monotonic", side_effect=[0,271]):
            fcntl.flock(other, fcntl.LOCK_EX)
            with self.assertRaisesRegex(RuntimeError, "still starting"):
                ready.prepare(device_set=self.root, udid="abc")
            choose.assert_not_called()

    def test_missing_heavy_slot_stops_before_device_access(self):
        del os.environ["FACTORY_LOCK_HEAVY"]
        with patch.object(ready, "choose") as choose, self.assertRaisesRegex(RuntimeError, "lock heavy"):
            ready.prepare(device_set=self.root, udid="abc")
        choose.assert_not_called()

    def test_private_set_cannot_fall_back_to_default(self):
        with patch.object(ready, "choose") as choose:
            with self.assertRaises(RuntimeError):
                ready.prepare(udid="abc")
            with self.assertRaises(FileNotFoundError):
                ready.prepare(udid="abc", device_set=self.root / "absent")
            choose.assert_not_called()

    def test_select_latest_supported_runtime_and_reject_duplicates(self):
        model = "iPhone X"
        runtimes = [dict(isAvailable=True, name="iOS "+v, version=v, identifier=v,
                         supportedDeviceTypes=[dict(name=model, identifier="type")]) for v in ["27.9","27.10"]]
        devices = {r["version"]: [dict(name=model, udid=r["version"], deviceTypeIdentifier="type")]
                   for r in runtimes}
        def select(version=None):
            data = [json.dumps({"devices": devices}), json.dumps({"runtimes": runtimes})]
            with patch.object(ready, "read", side_effect=data):
                return ready.choose([], model=model, version=version)["udid"]
        self.assertEqual(select(), "27.10")
        self.assertEqual(select("27.9"), "27.9")
        devices["27.10"].append(dict(name=model, udid="duplicate", deviceTypeIdentifier="type"))
        with self.assertRaisesRegex(RuntimeError, "found 2"):
            select()

    def test_private_cold_start_then_reuse(self):
        for state in ("Shutdown","Booted","Booting"):
            with self.subTest(state=state):
                device = {"udid":"abc", "state":state, "name":"private"}
                inventory = json.dumps({"devices":{"runtime":[device]}})
                with patch.object(ready, "read", side_effect=[inventory,"42","42"]) as read, \
                        patch.object(ready, "wait_quiet") as wait, patch.object(subprocess, "run") as run:
                    self.assertEqual(ready.prepare(udid="abc", device_set=self.root), "abc")
                    prefix = (ready.XCRUN, "simctl", "--set", str(self.root))
                    for call in read.call_args_list:
                        self.assertEqual(call.args[:4], prefix)
                    boot = run.call_args.args[0]
                    self.assertEqual(boot, [*prefix,"bootstatus","abc"] + (["-b"] if state=="Shutdown" else []))
                    self.assertEqual([c.args[1:] for c in wait.call_args_list],
                                     [(),("42",)] if state=="Shutdown" else [("42",)])

    def test_restarted_device_is_rejected(self):
        device = dict(udid="abc", state="Booted", name="private")
        with patch.object(ready, "choose", return_value=device), patch.object(subprocess, "run"), \
                patch.object(ready, "wait_quiet"), patch.object(ready, "read", side_effect=["42","43"]), \
                self.assertRaisesRegex(RuntimeError, "restarted"):
            ready.prepare(udid="abc", device_set=self.root)

    def test_pack_boot_cannot_skip_heavy_slot(self):
        del os.environ["FACTORY_LOCK_HEAVY"]
        adapter = Path(__file__).parent / "bin/xcrun"
        result = subprocess.run([adapter, "simctl", "--set", self.root, "boot", "abc"],
                                capture_output=True, text=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("lock heavy", result.stderr)

    def test_ui_session_requires_executable_adapter(self):
        helper = str(Path(__file__).resolve())
        with patch.object(sys, "argv", ["ready.py","session",helper]), \
                patch.object(ready, "__file__", str(self.root / "ready.py")), \
                patch.object(os, "execve") as run, self.assertRaisesRegex(RuntimeError, "adapter"):
            ready.main()
        run.assert_not_called()

    def test_ui_session_scopes_adapter_to_trusted_helper(self):
        helper = str(Path(__file__).resolve())
        args = [helper, "--set", str(self.root), "--", "iPhone Duo (iOS 27.2)"]
        path = os.environ["PATH"]
        with patch.object(sys, "argv", ["ready.py","session",*args]), \
                patch.object(os, "execve", side_effect=SystemExit) as run, self.assertRaises(SystemExit):
            ready.main()
        command, argv, env = run.call_args.args
        self.assertEqual((command,argv), ("/bin/sh", ["sh",*args]))
        self.assertEqual(env["PATH"], str(Path(helper).parent / "bin") + os.pathsep + path)
        self.assertEqual(os.environ["PATH"], path)

    def test_xcode_uses_one_pinned_destination_and_preserves_filters(self):
        import run_tests
        with patch.object(sys, "argv", ["run_tests.py","--only","Target/Class/testName"]), \
                patch.object(ready, "prepare", return_value="abc") as prepare, patch.object(os, "execlp") as run:
            run_tests.main()
            prepare.assert_called_once_with(model="iPhone 17 Pro")
            args = run.call_args.args
            self.assertEqual(args[args.index("-destination")+1], "platform=iOS Simulator,id=abc")
            self.assertEqual(args[args.index("-parallel-testing-enabled")+1], "NO")
            self.assertEqual(args[args.index("-jobs")+1], "4")
            self.assertNotIn("-parallel-testing-worker-count", args)
            self.assertIn("-only-testing:Target/Class/testName", args)
            self.assertIn(str(Path.cwd()/"ios/DerivedData/PackageCache"), args)


if __name__ == "__main__":
    unittest.main()
