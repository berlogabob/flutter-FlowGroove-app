#!/usr/bin/env python3
"""One full clumsy-user run: organizer goes live on device A, then each follower role on device B.

Needs the Firebase emulators running (auth, firestore, functions), the emulator app build on both
devices, and the web build served for the web roles (see README.md).

    uv run scripts/clumsy_bot/run_all.py --host emulator-5554 --follower emulator-5556
"""
import argparse, json, os, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import bot  # noqa: E402

PROJECT = os.environ.get("GCLOUD_PROJECT", "repsync-app-8685c")
FIRESTORE = os.environ.get("FIRESTORE_EMULATOR_HOST", "127.0.0.1:8080")


def band_exists():
    url = f"http://{FIRESTORE}/v1/projects/{PROJECT}/databases/(default)/documents/bands/live-jam-band"
    try:
        urllib.request.urlopen(urllib.request.Request(url, headers={"Authorization": "Bearer owner"}))
        return True
    except urllib.error.HTTPError:
        return False


def seed():
    env = dict(os.environ, FIRESTORE_EMULATOR_HOST=FIRESTORE,
               FIREBASE_AUTH_EMULATOR_HOST=os.environ.get("FIREBASE_AUTH_EMULATOR_HOST", "127.0.0.1:9099"))
    subprocess.run(["node", str(HERE.parent / "seed_live_jam_roles.js")], env=env, check=True)
    # Reseeding deletes the old band; the functions emulator's onBandDeleted then
    # wipes the band just recreated. Wait it out and seed once more (no delete then).
    time.sleep(8)
    if not band_exists():
        subprocess.run(["node", str(HERE.parent / "seed_live_jam_roles.js")], env=env, check=True)
    assert band_exists(), "seeded band is missing"


def live_session_id():
    """Newest session with status 'live', read from the Firestore emulator (owner token skips rules)."""
    url = f"http://{FIRESTORE}/v1/projects/{PROJECT}/databases/(default)/documents/liveSessions?pageSize=100"
    req = urllib.request.Request(url, headers={"Authorization": "Bearer owner"})
    docs = json.load(urllib.request.urlopen(req)).get("documents", [])
    live = [d for d in docs if d["fields"].get("status", {}).get("stringValue") == "live"]
    live.sort(key=lambda d: d["createTime"])
    return live[-1]["name"].rsplit("/", 1)[1] if live else None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--host", default="emulator-5554")
    p.add_argument("--follower", default="emulator-5556")
    p.add_argument("--web", default="http://10.0.2.2:8765", help="web build as the follower device sees it")
    p.add_argument("--roles", default="organizer,drummer,outsider,newcomer",
                   help="comma-separated roles; 'singers' expands to the seven singer-* roles")
    p.add_argument("--backend", default=os.environ.get("BOT_BACKEND", "claude"))
    p.add_argument("--model", default=os.environ.get("BOT_MODEL", "sonnet"))
    p.add_argument("--max-steps", type=int, default=40)
    p.add_argument("--out", type=Path, default=HERE / "runs")
    p.add_argument("--no-seed", action="store_true", help="keep the current emulator data, e.g. to rerun followers")
    a = p.parse_args()
    if not a.no_seed:
        seed()
    roles = []
    for r in a.roles.split(","):
        roles += sorted(bot.SINGER_ROLES) if r == "singers" else [r]
    reports = []
    for role in roles:
        serial = a.host if role == "organizer" else a.follower
        link = None
        if bot.ROLES[role]["surface"] == "web":
            sid = live_session_id()
            link = f"{a.web}/#/live?s={sid}" if sid else f"{a.web}/"
        print(f"== {role} on {serial}" + (f" with {link}" if link else ""), flush=True)
        r = bot.run(role, serial, link, a.backend, a.model, a.max_steps, a.out)
        print(json.dumps({k: r[k] for k in ("steps", "result", "cost_usd")}), f"{len(r['findings'])} findings", flush=True)
        reports.append(r)
        if role == "organizer" and not live_session_id():
            print("No live session after the organizer's run; followers will find nothing to follow.", flush=True)
    (a.out / "last_run.json").write_text(json.dumps(reports, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
