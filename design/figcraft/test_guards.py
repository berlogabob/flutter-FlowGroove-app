"""Runs the tests of the other design tools and of the git hooks here too: CI only discovers this folder."""

import os
import subprocess
import unittest
from pathlib import Path

DESIGN = Path(__file__).resolve().parents[1]


class HookScenarios(unittest.TestCase):
    def test_hooks(self):
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        run = subprocess.run(["bash", str(DESIGN / "test_hooks.sh")], env=env, text=True, capture_output=True)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)


def load_tests(loader, tests, _pattern):
    for path in sorted(DESIGN.glob("test_*.py")):
        tests.addTests(loader.loadTestsFromName(f"design.{path.stem}"))
    return tests
