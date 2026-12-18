import contextlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
from types import SimpleNamespace
import tempfile
import unittest

source = Path(os.environ.get("LOCAL_AI_SWITCH_SOURCE", Path(__file__).parents[1] / "local-ai-switch.py"))
spec = importlib.util.spec_from_file_location("local_ai_switch", source)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SwitchTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.active = {"lmstudio.service"}
        self.calls = []
        self.fail = None

    def control(self, *args):
        self.calls.append(args)
        if args[0] == "show":
            return SimpleNamespace(stdout="active" if args[1] in self.active else "inactive")
        if args[0] == "stop":
            self.active.discard(args[1])
        if args[0] == "start":
            self.assertNotIn({"strata.service": "lmstudio.service", "lmstudio.service": "strata.service"}[args[1]], self.active)
            if args[1] == self.fail:
                raise subprocess.CalledProcessError(1, "systemctl")
            self.active.add(args[1])
        return SimpleNamespace(stdout="")

    def run_switch(self, engine):
        with contextlib.redirect_stdout(io.StringIO()):
            module.switch(engine, self.directory, self.control)

    def test_switch_both_ways_stops_previous_engine_first(self):
        self.run_switch("strata")
        self.assertEqual(self.active, {"strata.service"})
        self.run_switch("lmstudio")
        self.assertEqual(self.active, {"lmstudio.service"})

    def test_gaming_gate_leaves_services_alone(self):
        (self.directory / "active").touch()
        with self.assertRaises(RuntimeError):
            self.run_switch("strata")
        self.assertEqual(self.calls, [])

    def test_failure_restores_previous_engine(self):
        self.fail = "strata.service"
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_switch("strata")
        self.assertEqual(self.active, {"lmstudio.service"})

    def test_switch_strata_model_restarts_strata(self):
        self.run_switch("strata")
        self.calls.clear()
        module.switch("strata", self.directory, self.control, model="sc117")
        self.assertEqual((self.directory / "strata-model").read_text(), "STRATA_MODEL=sc117\n")
        self.assertLess(self.calls.index(("stop", "strata.service")), self.calls.index(("start", "strata.service")))
        self.run_switch("strata")
        self.assertEqual((self.directory / "strata-model").read_text(), "STRATA_MODEL=stock\n")

    def test_failed_model_switch_restores_previous_strata_model(self):
        self.run_switch("strata")

        def fail_sc117(*args):
            if args == ("start", "strata.service") and (self.directory / "strata-model").read_text().strip():
                raise subprocess.CalledProcessError(1, "systemctl")
            return self.control(*args)

        with self.assertRaises(subprocess.CalledProcessError):
            module.switch("strata", self.directory, fail_sc117, model="sc117")
        self.assertEqual(self.active, {"strata.service"})

    def test_failure_does_not_start_previously_stopped_engine(self):
        self.active.clear()
        self.fail = "strata.service"
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_switch("strata")
        self.assertEqual(self.active, set())

    def test_skipped_start_is_reported_and_previous_engine_restored(self):
        def skipped(*args):
            if args == ("start", "strata.service"):
                return SimpleNamespace(stdout="")
            return self.control(*args)
        with self.assertRaises(RuntimeError):
            module.switch("strata", self.directory, skipped)
        self.assertEqual(self.active, {"lmstudio.service"})


if __name__ == "__main__":
    unittest.main()
