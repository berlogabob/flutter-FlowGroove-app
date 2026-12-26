#!/usr/bin/env python3
"""Checks for release, maintenance and platform files. Stdlib only; runs on made-up folders.

Usage: python3 scripts/test_release_scripts.py
Every outside command (curl, make, gh, pkill, ...) is a fake: nothing is built, sent or deleted.
"""

import io
import json
import os
import plistlib
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import types
import unittest
import urllib.request  # before poster.py: patch.dict would drop a module first loaded inside it
from pathlib import Path
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parent.parent


def read(name):
    return (ROOT / name).read_text()


class Folder(unittest.TestCase):
    """A scratch project with copies of the named files and fake commands on PATH."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        (self.tmp / "bin").mkdir()
        self.log = self.tmp / "bin" / "log"

    def copy(self, *names):
        for name in names:
            (self.tmp / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / name, self.tmp / name)

    def fake(self, name, body="exit 0"):
        path = self.tmp / "bin" / name
        path.write_text(f'#!/bin/sh\necho "{name} $*" >> "{self.log}"\n{body}\n')
        path.chmod(0o755)

    def sh(self, *command, **extra):
        env = {**os.environ, "PATH": f"{self.tmp / 'bin'}:{os.environ['PATH']}", **extra.pop("env", {})}
        return subprocess.run(command, cwd=self.tmp, capture_output=True, text=True, env=env, timeout=60, **extra)

    def calls(self):
        return self.log.read_text() if self.log.exists() else ""


class HealthCheck(Folder):
    def run_check(self, failing_url):
        self.copy("scripts/health-check-prod.sh")
        self.fake("curl", f'case "$*" in *{failing_url}*) exit 22;; *.env*) exit 22;; esac\necho FIREBASE_API_KEY')
        self.fake("make")
        self.fake("sleep")
        return self.sh("bash", "scripts/health-check-prod.sh")

    def test_broken_app_config_does_not_claim_a_restore(self):
        result = self.run_check("app.flowgroove.app/config.js")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("NOT rolled back", result.stdout)
        self.assertNotIn("auto-rollback", self.calls())

    def test_broken_site_still_rolls_back_and_every_request_is_bounded(self):
        result = self.run_check("https://flowgroove.app/")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("make auto-rollback", self.calls())
        requests = [line for line in self.calls().splitlines() if line.startswith("curl ")]
        self.assertTrue(requests)
        for line in requests:
            self.assertIn("--max-time", line)


class SessionEnd(Folder):
    def test_backups_and_temporary_files_survive(self):
        self.copy("scripts/session-end.sh")
        for name in ("notes.bak", "writing.tmp", ".DS_Store"):
            (self.tmp / name).write_text("x")
        result = self.sh("bash", "scripts/session-end.sh", "t", input="n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.tmp / "notes.bak").exists())
        self.assertTrue((self.tmp / "writing.tmp").exists())
        self.assertFalse((self.tmp / ".DS_Store").exists())


class Makefiles(Folder):
    def test_packaging_never_empties_docs(self):
        out = subprocess.run(["make", "-n", "package-github-pages"], cwd=ROOT, capture_output=True, text=True).stdout
        self.assertIn('rm -rf "dist/github-pages"', out)
        self.assertNotIn('rm -rf "docs"', out)

    def test_release_refuses_uncommitted_changes(self):
        self.copy("Makefile", "scripts/activity-release.mk")
        git = lambda *a: subprocess.run(["git", *a], cwd=self.tmp, check=True, capture_output=True)
        git("init", "-q")
        git("config", "user.email", "t@t")
        git("config", "user.name", "t")
        (self.tmp / ".gitignore").write_text("bin/\n")
        git("add", "-A")
        git("commit", "-qm", "init")
        clean = self.sh("make", "check-clean-tree")
        self.assertEqual(clean.returncode, 0, clean.stdout + clean.stderr)
        (self.tmp / "unfinished.dart").write_text("x")
        self.assertNotEqual(self.sh("make", "check-clean-tree").returncode, 0)
        text = read("Makefile")
        self.assertIn("RELEASE_GIT_PATHS ?= pubspec.yaml web/version.json\n", text)
        for target in ("\nrelease-all:\n", "\nrelease:\n"):
            self.assertIn("check-clean-tree", text.split(target)[1].split("\n\n")[0])

    def test_a_failed_commit_or_release_stops(self):
        text = read("Makefile")
        self.assertNotRegex(text, r"git commit[^\n]*\|\| echo")
        recipe = text.split("\nrelease:\n")[1].split("\nCURRENT_BRANCH")[0]
        for problem in ("not installed", "not authenticated", "already exists: the local"):
            line = recipe.index(problem)
            self.assertIn("exit 1", recipe[line : line + 200], problem)
        self.assertNotIn("&& \\\n\t\t\t\techo", recipe)

    def test_rules_deploy_includes_indexes(self):
        self.assertIn("firebase deploy --only firestore:rules,firestore:indexes,storage", read("Makefile"))

    def test_ftp_password_is_not_on_the_command_line(self):
        lines = [line for line in read("Makefile").splitlines() if "lftp -c" in line]
        self.assertTrue(lines)
        for line in lines:
            self.assertIn('LFTP_PASSWORD="$$FTP_PASS" lftp -c', line)
            self.assertIn("open --env-password", line)
            self.assertEqual(line.count("$$FTP_PASS"), 1)

    def test_demo_builds_keep_the_local_config(self):
        for name in ("Makefile", "Makefile.hugo"):
            self.assertNotIn("web/config.demo.js web/config.js", read(name), name)
        self.assertNotIn("docs-config.js.backup", read("Makefile"))

    def test_no_deploy_target_commits_the_ignored_app_folder(self):
        self.assertNotIn("\ndeploy-all:", read("Makefile.hugo"))
        self.assertNotIn("Makefile.hugo deploy-all", read("Makefile"))


class CheckRun(Folder):
    def test_emulators_of_another_run_are_left_alone(self):
        self.copy("scripts/check_run.sh")
        self.fake("curl")
        self.fake("pkill")
        self.fake("firebase")
        self.sh("bash", "scripts/check_run.sh", "bogus")
        self.assertNotIn("pkill", self.calls())

    def test_a_partly_running_set_is_not_killed(self):
        self.copy("scripts/check_run.sh")
        self.fake("curl", 'case "$*" in *8080*) exit 0;; esac\nexit 7')
        self.fake("pkill")
        self.fake("firebase")
        self.fake("sleep")
        result = self.sh("bash", "scripts/check_run.sh", "bogus")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("pkill", self.calls())

    def test_an_area_without_a_result_fails_the_run(self):
        self.copy("scripts/check_run_areas.sh")
        child = self.tmp / "scripts" / "check_run.sh"
        child.write_text(
            '#!/bin/sh\n[ "$CHECK_ONLY" = SG ] && exit 1\n'
            'echo \'[{"id":"AU-01","title":"t","status":"pass","message":""}]\' > build/check/$1.json\n'
        )
        child.chmod(0o755)
        self.fake("uv", 'shift 2\nexec python3 "$@"')
        (self.tmp / "build/check").mkdir(parents=True)
        (self.tmp / "build/check/web.json").write_text('[{"id":"OLD","title":"t","status":"pass","message":""}]')
        result = self.sh("bash", "scripts/check_run_areas.sh", "web", env={"CHECK_AREAS": "SG AU"})
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        rows = {r["id"]: r for r in json.loads((self.tmp / "build/check/web.json").read_text())}
        self.assertEqual(rows["RUN-SG"]["status"], "fail")
        self.assertEqual(rows["AU-01"]["status"], "pass")
        self.assertNotIn("OLD", rows)


class SmallScripts(Folder):
    def test_a_failed_roadmap_fetch_keeps_the_last_snapshot(self):
        self.copy("scripts/fetch-roadmap.sh")
        (self.tmp / "site/data").mkdir(parents=True)
        (self.tmp / "site/data/roadmap.json").write_text("kept")
        self.fake("gh", "exit 1")
        self.fake("jq", "cat >/dev/null")
        self.sh("bash", "scripts/fetch-roadmap.sh")
        self.assertEqual((self.tmp / "site/data/roadmap.json").read_text(), "kept")

    def test_build_date_is_utc(self):
        self.copy("scripts/update-version-json.sh")
        (self.tmp / "pubspec.yaml").write_text("version: 1.2.3+4\n")
        (self.tmp / "web").mkdir()
        self.fake("date", 'echo "args=$TZ $*"')
        self.sh("bash", "scripts/update-version-json.sh")
        self.assertIn("-u", json.loads((self.tmp / "web/version.json").read_text())["buildDate"].split())


class Analyze(unittest.TestCase):
    def test_a_recording_without_beats_is_refused(self):
        librosa = MagicMock()
        librosa.load.return_value = ([0.0] * 10, 22050)
        librosa.beat.beat_track.return_value = (0, [])
        librosa.frames_to_time.return_value = []
        stubs = {name: MagicMock() for name in ("numpy", "scipy", "scipy.signal", "scipy.cluster")}
        with patch.dict(sys.modules, {"librosa": librosa, **stubs}):
            module = runpy.run_path(str(ROOT / "scripts/audio_structure/analyze.py"))
            with self.assertRaises(SystemExit) as stop:
                module["main"](["quiet.wav"])
        self.assertIn("beats", str(stop.exception.code))


class Flows(unittest.TestCase):
    def test_a_failed_flow_fails_the_suite(self):
        cap = types.SimpleNamespace(RUN="/nowhere", reset=lambda: None, nodes=lambda: [], cap=lambda *a: None)
        with patch.dict(sys.modules, {"cap": cap}), patch.object(sys, "argv", ["flows.py", "metronome"]), \
                patch("time.sleep"), patch("sys.stdout", new=io.StringIO()):
            with self.assertRaises(SystemExit) as stop:
                runpy.run_path(str(ROOT / "scripts/audit_crawl/flows.py"))
        self.assertEqual(stop.exception.code, 1)


def load_poster():
    """poster.py with stand-ins for its packages; JSON stands in for YAML."""

    class Exit(Exception):
        pass

    class Typer:
        def __init__(self, **kwargs):
            pass

        def command(self, *args, **kwargs):
            return lambda function: function

        def add_typer(self, *args, **kwargs):
            pass

    typer = types.SimpleNamespace(Typer=Typer, Exit=Exit, Option=lambda default, *a, **k: default,
                                  secho=lambda *a, **k: None, echo=lambda *a, **k: None)
    stubs = {
        "typer": typer,
        "frontmatter": MagicMock(),
        "yaml": types.SimpleNamespace(safe_load=json.loads, safe_dump=lambda data, **k: json.dumps(data)),
        "dotenv": types.SimpleNamespace(load_dotenv=lambda *a: None),
    }
    with patch.dict(sys.modules, stubs):
        return runpy.run_path(str(ROOT / "poster/poster.py")), Exit


class Poster(Folder):
    def post(self, poster, name, social):
        (self.tmp / f"{name}.md").write_text("")
        (self.tmp / f"{name}.social.yaml").write_text(json.dumps(social))

    def test_a_short_slug_does_not_match_a_longer_one(self):
        poster, _ = load_poster()
        poster["_paths"].__globals__["BLOG"] = self.tmp
        self.post(poster, "2026-01-01-sync", {})
        self.post(poster, "2026-02-02-offline-sync", {})
        self.assertEqual(poster["_paths"]("sync")[0].name, "2026-01-01-sync.md")

    def test_a_lost_reply_is_not_sent_twice(self):
        poster, Exit = load_poster()
        publish = poster["publish_telegram"]
        publish.__globals__["BLOG"] = self.tmp
        self.post(poster, "2026-01-01-x", {"telegram": {"text": "hi", "message_id": None}})
        send = MagicMock(side_effect=TimeoutError())
        env = {"TELEGRAM_BOT_TOKEN": "t", "TELEGRAM_CHANNEL_ID": "c"}
        with patch.dict(os.environ, env), patch("urllib.request.urlopen", send):
            with self.assertRaises(TimeoutError):
                publish("x", dry_run=False)
            self.assertIsNotNone(send.call_args.kwargs.get("timeout"))
            with self.assertRaises(Exit):
                publish("x", dry_run=False)
        self.assertEqual(send.call_count, 1)

    def test_a_title_without_latin_letters_is_refused(self):
        poster, Exit = load_poster()
        poster["draft"].__globals__["BLOG"] = self.tmp
        with self.assertRaises(Exit):
            poster["draft"](title="Привет", commits="")


class Platforms(unittest.TestCase):
    def plist(self, name):
        return plistlib.loads((ROOT / name).read_bytes())

    def test_ios_explains_the_camera_and_the_photo_library(self):
        info = self.plist("ios/Runner/Info.plist")
        self.assertTrue(info.get("NSCameraUsageDescription"))
        self.assertTrue(info.get("NSPhotoLibraryUsageDescription"))

    def test_the_microphone_prompt_names_recording(self):
        for name in ("ios/Runner/Info.plist", "macos/Runner/Info.plist"):
            self.assertIn("record", self.plist(name)["NSMicrophoneUsageDescription"], name)

    def test_the_mac_sandbox_allows_chosen_files_and_printing(self):
        for name in ("macos/Runner/DebugProfile.entitlements", "macos/Runner/Release.entitlements"):
            granted = self.plist(name)
            self.assertIs(granted.get("com.apple.security.files.user-selected.read-write"), True, name)
            self.assertIs(granted.get("com.apple.security.print"), True, name)


class Workflow(unittest.TestCase):
    def test_a_push_to_the_release_branch_is_compared_with_what_was_there(self):
        self.assertIn("github.ref == 'refs/heads/second01' && github.event.before", read(".github/workflows/checks.yml"))


if __name__ == "__main__":
    unittest.main()
