#!/usr/bin/env python3
"""Unattended plan runner: pi (Studio ornith 35b) and codex execute tiny tasks; this script verifies,
commits, ledgers and rolls back. Zero Claude tokens. Usage: plan_run.py [--only T01,T02] [--dry-run]
Plan: docs/plans/ux-remediation/{PLAN.md,tasks.json}; ledger: ledger.jsonl next to it."""
import json, os, shlex, subprocess, sys, time
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
PLAN = REPO / os.environ.get("PLAN_DIR", "docs/plans/ux-remediation")
WT = REPO.parent / os.environ.get("PLAN_WT", "flutter_repsync_ux")
PFX = os.environ.get("PLAN_PREFIX", "fix(ux)")  # git worktree, isolates the user's dirty main tree
PI = Path.home() / ".claude/skills/pi-delegate/scripts/pi-run.sh"
LEDGER = PLAN / "ledger.jsonl"
JBR = "/Applications/Android Studio.app/Contents/jbr/Contents/Home"  # env JAVA_HOME is stale; gradle needs this
PRE = "set -o pipefail; "
STUCK = 124
# analyzer gate: fail only on error-level issues. Capture first: under pipefail,
# "! dart analyze | rg" turned analyze's own exit 3 into a pass (L02/L04 committed non-compiling code).
DARTAN = "dartan(){ local o rc; o=$(dart analyze \"$@\" 2>&1); rc=$?; [ $rc -le 3 ] || { printf '%s\\n' \"$o\"; return $rc; }; ! printf '%s\\n' \"$o\" | grep -E '^\\s*error -'; }; "  # errors print to the ledger
PI_MODELS = {"ornith": "ollama/ornith-1.5:35b", "flint": "unsloth/flint-v1.1-GGUF"}  # Studio ids
CODEX_DEFAULT = os.environ.get("CODEX_MODEL", "gpt-6-luna")  # task "model": "gpt-6.1-terra" for logic

def sh(cmd, cwd=WT, timeout=1800, env=None):
    try:
        p = subprocess.run(["bash", "-c", cmd], cwd=cwd, capture_output=True, text=True, timeout=timeout,
                           env={**os.environ, "JAVA_HOME": JBR, **(env or {})})
    except subprocess.TimeoutExpired as e:  # R2: a hung executor is "stuck", not a dead runner
        return STUCK, str(e.stdout or "")[-1500:]
    return p.returncode, (p.stdout + p.stderr)

def verify(task):
    # analyzer: fail only on error-level issues (baseline has 0 errors, ~238 infos)
    v = task["verify"].replace("dart analyze", "dartan")
    pre = PRE + DARTAN
    # "( v )" with spaces: "((" would be read by bash as an arithmetic command
    # Codex's sandboxed flutter runs leave a hook hash without hook.dill ("Building native assets
    # failed", F110): the build-hook cache is regenerable, so verify always starts without it.
    pre += "rm -rf .dart_tool/hooks_runner; "
    rc, out = sh(pre + (f"( {v} ) && make design-guard" if v.strip() else "make design-guard"), timeout=1500)
    return rc == 0, out[-2500:]

def run_exec(ex, task):
    files = " ".join(task["files"])
    if ex.startswith("pi"):
        # pi-run.sh treats file args as files to READ and aborts on missing ones (new files)
        files = " ".join(f for f in task["files"] if (WT / f).is_file())
        env = {"PI_VERIFY": "", "PI_MAX_ITERS": "1", "PI_CHECKPOINT": "0", "PI_TIMEOUT": str(task.get("timeout", 540)),
               "PI_MODEL": PI_MODELS[ex.split(":")[1] if ":" in ex else task.get("pi_model", "ornith")]}
        cmd = f'"{PI}" {shlex.quote(task["prompt"])} {files}'
        return sh(cmd, env=env, timeout=task.get("timeout", 540) + 60)
    model = f'-m {task.get("model", CODEX_DEFAULT)} '
    cmd = f'codex exec {model}{os.environ.get("CODEX_ARGS", "")} -C "{WT}" {shlex.quote(task["prompt"] + " Allowed files: " + (files or "any under lib/"))} </dev/null'
    return sh(cmd, timeout=task.get("codex_timeout", 900))

def executors(t):
    """compare: ornith then flint on the same task, codex last; else executor (+codex fallback)."""
    if (PLAN / ".force_codex").exists(): return ["codex"]  # touch to bypass pi while Studio is offline
    tail = ["codex"] if not os.environ.get("NO_CODEX") else []
    if t.get("compare"): return ["pi:ornith", "pi:flint"] + tail
    return [t["executor"]] + (tail if t["executor"].startswith("pi") else [])

def model_of(ex, t):
    if ex.startswith("pi"): return PI_MODELS[ex.split(":")[1] if ":" in ex else t.get("pi_model", "ornith")]
    return t.get("model", CODEX_DEFAULT)

def write_status(plan, recs):
    """R3: STATUS.md = one line per task from the ledger: last verdict per executor."""
    last = {}
    for r in recs: last.setdefault(r["id"], {})[r["executor"]] = r
    lines = ["| task | title | state | attempts |", "|---|---|---|---|"]
    for t in plan["tasks"]:
        runs = last.get(t["id"], {})
        state = "done" if any(r["verdict"] == "pass" and r.get("committed", True) for r in runs.values()) else \
                ("stuck" if any(r["verdict"] == "stuck" for r in runs.values()) else ("failed" if runs else "pending"))
        att = ", ".join(f'{e}={r["verdict"]}/{r["secs"]}s' for e, r in runs.items())
        lines.append(f'| {t["id"]} | {t["title"]} | {state} | {att} |')
    (PLAN / "STATUS.md").write_text("\n".join(lines) + "\n")

def guard(task):
    """Fail closed: only allowlisted files may change; must_contain symbols must exist (pi once passed an empty interface + a stray file)."""
    out = sh("git status --porcelain --untracked-files=all")[1].splitlines()
    changed = [l[3:].strip() for l in out]
    allowed = task["files"]
    stray = [c for c in changed if not any(c == a or c.startswith(a.rstrip("/") + "/") for a in allowed)]
    if stray: return False, "files outside allowlist: " + ", ".join(stray)
    need = task.get("must_contain", [])
    if need:
        text = "".join((WT / f).read_text() for f in task["files"] if (WT / f).is_file() and f.endswith(".dart"))
        miss = [n for n in need if n not in text]
        if miss: return False, "missing symbols: " + ", ".join(miss)
    return True, ""

def log_tail(rc, out):
    return f"timed out (exit {rc}): " + out[-600:]

def diffstat():
    return sh("git diff --shortstat HEAD")[1].strip()

def rollback():
    sh("git reset -q && git checkout -- . && git clean -fdq")

def main():
    import fcntl
    lock = open(PLAN / f'.lock-{WT.name}', 'w')  # one lock per worktree: lanes run in parallel
    try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError: sys.exit('another plan_run is active')
    only = next((a.split("=")[1].split(",") for a in sys.argv if a.startswith("--only=")), None)
    dry = "--dry-run" in sys.argv
    sh("git update-index --skip-worktree analysis_options.yaml")  # dart analyze rewrites it
    # rollback() resets and cleans the whole worktree: it must hold nobody's work when we start.
    rc, pending = sh("git status --porcelain")
    if not dry and (rc != 0 or pending.strip()):
        sys.exit(f"{WT} is not a clean git tree; commit or move the work first:\n{pending}")
    plan = json.loads((PLAN / "tasks.json").read_text())
    recs = [json.loads(l) for l in LEDGER.read_text().splitlines()] if LEDGER.exists() else []
    done = {r["id"] for r in recs if r["verdict"] == "pass" and r.get("committed", True)}
    def log(rec):
        recs.append(rec)
        with LEDGER.open("a") as f: f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        write_status(plan, recs)
        print(rec["id"], rec["executor"], rec["model"], rec["verdict"], rec["diff"], flush=True)
    for t in plan["tasks"]:
        if only and t["id"] not in only: continue
        if t.get("skip"): print(t["id"], "skipped:", t["skip"]); continue
        if t["id"] in done: print(t["id"], "already passed"); continue
        if any(a not in done for a in t.get("after", [])):
            print(t["id"], "skipped: dependency not passed", t["after"]); continue
        order = executors(t)
        if dry: print(t["id"], order, t["title"]); continue
        passed = {}  # compare mode: executor -> (secs, patch) of verified runs, committed after both models ran
        for n, ex in enumerate(order, 1):
            if ex == "codex" and passed: break  # a local model already passed
            t0 = time.time(); rollback()
            start = sh("git rev-parse HEAD")[1].strip()
            rc, log_ = run_exec(ex, t)
            head = sh("git rev-parse HEAD")[1].strip()
            if head != start:
                sh(f"git reset -q --hard {shlex.quote(start)}")
                rollback()
                log(dict(id=t["id"], finding=t["finding"], executor=ex, model=model_of(ex, t), attempt=n,
                         secs=round(time.time() - t0), exec_rc=rc, verdict="fail", diff="", verify_tail="executor moved HEAD"))
                continue
            if rc == STUCK:
                log(dict(id=t["id"], finding=t["finding"], executor=ex, model=model_of(ex, t), attempt=n,
                         secs=round(time.time() - t0), exec_rc=rc, verdict="stuck", diff=diffstat(), verify_tail=log_tail(rc, log_)))
                rollback(); continue
            dirty = bool(sh("git status --porcelain")[1].strip())
            ok, vout = verify(t)
            if not dirty:  # N8/F118: a green verify with no diff was a vacuous pass (S6.1)
                ok, vout = False, "no changes made"
            if ok:
                ok, vout = guard(t)
            stat = diffstat()
            if ok and t.get("suite", False):  # opt-in; default = targeted verify, full suite runs in push-verified (user 2026-11-23)
                rc2, o2 = sh(PRE + "flutter test 2>&1 | tail -8", timeout=3000)
                if rc2 != 0: ok, vout = False, 'FULL SUITE FAILED: ' + o2[-400:]
            if ok and t.get("compare"):  # keep the verified patch, try the next model on a clean tree
                sh("git add -A")
                passed[ex] = (round(time.time() - t0), sh("git diff --cached --binary HEAD")[1])
                log(dict(id=t["id"], finding=t["finding"], executor=ex, model=model_of(ex, t), attempt=n,
                         secs=passed[ex][0], exec_rc=rc, verdict="pass", diff=stat, verify_tail="", committed=False))
                rollback(); continue
            if ok and dirty:  # hooks (design-guard, Design-Approved) may refuse the commit: that is a fail
                message = f'{PFX}: {t["id"]} {t["title"]} [{t["finding"]}] via {ex}'
                commit_rc, commit_out = sh(f"git add -A && git commit -qm {shlex.quote(message)}")
                if commit_rc != 0:
                    ok, vout = False, "COMMIT FAILED: " + commit_out[-1500:]
            if ok: done.add(t["id"])
            else: rollback()
            log(dict(id=t["id"], finding=t["finding"], executor=ex, model=model_of(ex, t), attempt=n,
                     secs=round(time.time() - t0), exec_rc=rc, verdict="pass" if ok else "fail", diff=stat,
                     verify_tail=vout if not ok else ""))
            if ok: break
        if passed:  # compare mode: commit the fastest verified model's patch
            win = min(passed, key=lambda e: passed[e][0])
            Path(PLAN / ".patch").write_text(passed[win][1])
            rc, out = sh(f'git apply --index "{PLAN / ".patch"}" && git commit -qm '
                         + shlex.quote(f'{PFX}: {t["id"]} {t["title"]} [{t["finding"]}] via {win}'))
            ok = rc == 0
            if ok: done.add(t["id"])
            else: rollback()
            log(dict(id=t["id"], finding=t["finding"], executor=win, model=model_of(win, t), attempt=0,
                     secs=passed[win][0], exec_rc=rc, verdict="pass" if ok else "fail", diff="winner",
                     verify_tail="" if ok else "COMMIT FAILED: " + out[-800:]))
    # final gate: full analyzer + test suite, honest exit code
    if not dry and not only:
        rc, out = sh(PRE + "flutter test 2>&1 | tail -15", timeout=3000)
        (PLAN / "FINAL.txt").write_text(f"flutter test exit={rc}\n{out}")
        print("final suite exit", rc)
        if rc != 0: sys.exit(1)

if __name__ == "__main__":
    main()
