"""Runnable stdlib checks for plan_run.py compare mode and stuck handling (fake executors, temp git repo)."""
import importlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))


class CompareMode(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.wt, self.plan = self.tmp / "wt", self.tmp / "plan"
        self.wt.mkdir(); self.plan.mkdir()
        g = lambda *a: subprocess.run(["git", *a], cwd=self.wt, check=True, capture_output=True)
        g("init", "-q"); g("config", "user.email", "t@t"); g("config", "user.name", "t")
        (self.wt / "a.txt").write_text("x\n"); g("add", "-A"); g("commit", "-qm", "init")
        tasks = [{"id": "T1", "finding": "F", "title": "t", "executor": "pi", "compare": True,
                  "files": ["a.txt"], "verify": "true", "prompt": "p"}]
        (self.plan / "tasks.json").write_text(json.dumps({"tasks": tasks}))
        os.environ.update(PLAN_DIR=str(self.plan), PLAN_WT=str(self.wt), NO_CODEX="1")
        import plan_run
        self.pr = importlib.reload(plan_run)

    def run_with(self, fake):
        secs = iter(range(0, 1000, 5))
        with patch.object(self.pr, "run_exec", fake), \
             patch.object(self.pr, "verify", lambda t: (True, "")), \
             patch.object(self.pr.time, "time", lambda: next(secs)), \
             patch.object(sys, "argv", ["plan_run.py", "--only=T1"]):
            self.pr.main()
        return [json.loads(l) for l in (self.plan / "ledger.jsonl").read_text().splitlines()]

    def test_both_models_run_and_one_patch_is_committed(self):
        def fake(ex, t):
            (self.wt / "a.txt").write_text(ex + "\n"); return 0, ""
        recs = self.run_with(fake)
        self.assertEqual([r["executor"] for r in recs], ["pi:ornith", "pi:flint", "pi:ornith"])
        self.assertEqual([r["model"] for r in recs[:2]], ["ollama/ornith-1.5:35b", "unsloth/flint-v1.1-GGUF"])
        self.assertEqual(recs[-1]["verdict"], "pass")
        self.assertEqual((self.wt / "a.txt").read_text(), "pi:ornith\n")
        log = subprocess.run(["git", "log", "--oneline"], cwd=self.wt, capture_output=True, text=True).stdout
        self.assertIn("T1 t [F] via pi:ornith", log)
        self.assertIn("| T1 | t | done |", (self.plan / "STATUS.md").read_text())

    def test_stuck_model_is_logged_and_other_model_wins(self):
        def fake(ex, t):
            if ex == "pi:ornith": return self.pr.STUCK, "hang"
            (self.wt / "a.txt").write_text("flint\n"); return 0, ""
        recs = self.run_with(fake)
        self.assertEqual(recs[0]["verdict"], "stuck")
        self.assertEqual(recs[-1]["executor"], "pi:flint")
        self.assertEqual((self.wt / "a.txt").read_text(), "flint\n")


class UserWork(CompareMode):
    def test_a_tree_with_uncommitted_work_is_left_alone(self):
        (self.wt / "a.txt").write_text("mine\n"); (self.wt / "new.txt").write_text("mine\n")
        with self.assertRaises(SystemExit):
            self.run_with(lambda ex, t: (0, ""))
        self.assertEqual((self.wt / "a.txt").read_text(), "mine\n")
        self.assertTrue((self.wt / "new.txt").exists())

    def test_a_failed_final_suite_fails_the_run(self):
        real = self.pr.sh
        def sh(cmd, **kwargs):
            return (1, "boom") if "flutter test" in cmd else real(cmd, **kwargs)
        (self.plan / "tasks.json").write_text(json.dumps({"tasks": []}))
        with patch.object(self.pr, "sh", sh), patch.object(sys, "argv", ["plan_run.py"]):
            with self.assertRaises(SystemExit) as stop:
                self.pr.main()
        self.assertTrue(stop.exception.code)

    test_both_models_run_and_one_patch_is_committed = None
    test_stuck_model_is_logged_and_other_model_wins = None


class AnalyzerGate(unittest.TestCase):
    def test_dartan_fails_on_error_and_passes_clean(self):
        import plan_run
        d = Path(tempfile.mkdtemp())
        (d / "bad.dart").write_text('int f() => "x";\n')
        (d / "ok.dart").write_text("int f() => 1;\n")
        run = lambda f: subprocess.run(["bash", "-c", plan_run.PRE + plan_run.DARTAN + f"dartan {f}"], cwd=d).returncode
        self.assertNotEqual(run("bad.dart"), 0)
        self.assertEqual(run("ok.dart"), 0)
        self.assertNotEqual(run("--no-such-option ok.dart"), 0)


if __name__ == "__main__":
    unittest.main()
