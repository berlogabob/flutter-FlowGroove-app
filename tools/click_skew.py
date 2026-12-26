#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy"]
# ///
"""How far apart do the clicks of two or more devices sound in one recording?

    uv run tools/click_skew.py recording.wav [--devices 4]
    uv run tools/click_skew.py --self-check

See docs/testing/live-sync-check.md.
"""

import argparse
import io
import shutil
import subprocess
import sys
import wave

import numpy as np

BLOCK_S = 0.001  # the recording is read in steps of 1 ms
PASS_MS = 30
# shortcut: clicks closer than 4 ms read as one; match each device's own click
# sound if a finer number is ever needed.
APART_BLOCKS = 4
RISE = 1.8  # a click is this much louder than the 4 ms before it


def envelope(source):
    """Loudness per 1 ms of a 16-bit wav (a path or a file object)."""
    with wave.open(source, "rb") as w:
        if w.getsampwidth() != 2:
            raise wave.Error("not 16-bit")
        channels, block = w.getnchannels(), round(w.getframerate() * BLOCK_S)
        seconds = block / w.getframerate()
        parts, last = [], 0.0
        while raw := w.readframes(block * 10000):
            x = np.frombuffer(raw, "<i2").reshape(-1, channels).mean(axis=1, dtype=np.float32)
            # The step between samples: keeps the sharp click, drops rumble.
            step = np.abs(np.diff(x, prepend=last))
            last = x[-1]
            step = step[: len(step) // block * block]
            parts.append(step.reshape(-1, block).max(axis=1))
    return np.concatenate(parts) if parts else np.zeros(0), seconds


def read(path):
    try:
        return envelope(path)
    except (wave.Error, EOFError):
        if not shutil.which("ffmpeg"):
            sys.exit("This file needs ffmpeg. Install it, or save the recording as 16-bit wav.")
        out = subprocess.run(
            ["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", "48000",
             "-acodec", "pcm_s16le", "-f", "wav", "-"],
            capture_output=True,
        )
        if out.returncode:
            sys.exit(f"ffmpeg could not read {path}: {out.stderr.decode(errors='replace').strip()}")
        return envelope(io.BytesIO(out.stdout))


def onsets(env, block_s):
    """Start times of the clicks, in seconds."""
    if not len(env):
        return []
    # Over the room noise, and not a faint echo of the loudest click.
    floor = max(np.median(env) * 8, env.max() * 0.12, 1.0)
    found, last = [], -APART_BLOCKS
    for i in np.flatnonzero(env > floor):
        before = env[max(0, i - APART_BLOCKS) : i]
        if i - last >= APART_BLOCKS and env[i] > RISE * before.max(initial=0.0):
            found.append(i * block_s)
            last = i
    return found


def beats(times, window_s=0.15):
    """Clicks that belong to one beat, one list per beat."""
    groups = []
    for t in times:
        if groups and t - groups[-1][0] < window_s:
            groups[-1].append(t)
        else:
            groups.append([t])
    return groups


def measure(times, devices):
    groups = beats(times)
    paired = [(g[0], (g[-1] - g[0]) * 1000) for g in groups if len(g) > 1]
    if not paired:
        return None
    at = np.array([p[0] for p in paired])
    gap = np.array([p[1] for p in paired])
    tenth = max(1, len(gap) // 10)
    return {
        "beats": len(groups),
        "short": sum(len(g) < devices for g in groups),
        "extra": sum(len(g) > devices for g in groups),
        "median": float(np.median(gap)),
        "p95": float(np.percentile(gap, 95)),
        "largest": float(gap.max()),
        "first": float(np.median(gap[:tenth])),
        "last": float(np.median(gap[-tenth:])),
        "slope": float(np.polyfit(at, gap, 1)[0] * 600) if len(gap) > 1 else 0.0,
        "minutes": float(at[-1] - at[0]) / 60,
    }


def report(r):
    print(f"Beats: {r['beats']} over {r['minutes']:.1f} min")
    print(f"Gap: median {r['median']:.0f} ms, 95 % {r['p95']:.0f} ms, largest {r['largest']:.0f} ms")
    print(
        f"Drift: {r['first']:.0f} ms at the start, {r['last']:.0f} ms at the end, "
        f"{r['slope']:+.1f} ms in 10 minutes"
    )
    if r["short"]:
        print(f"Beats with a click missing: {r['short']} (closer than 4 ms, or a device was silent)")
    if r["extra"]:
        print(f"Beats with a click too many: {r['extra']} (echo or noise)")
    if max(r["short"], r["extra"]) > 0.05 * r["beats"]:
        print("CHECK: too many beats without one click per device. Listen to the recording.")
        return 2
    ok = r["p95"] <= PASS_MS
    print(f"{'PASS' if ok else 'FAIL'}: 95 % within {r['p95']:.0f} ms, the mark is {PASS_MS} ms")
    return 0 if ok else 1


def self_check():
    rate = 48000
    t = np.arange(int(rate * 0.03)) / rate
    sound = np.zeros(rate * 10, np.float32)
    for beat in range(19):
        for delay, hz in ((0.0, 2000), (0.012, 3000)):
            start = round((0.25 + beat * 0.5 + delay) * rate)
            sound[start : start + len(t)] += 9000 * np.exp(-t / 0.003) * np.sin(2 * np.pi * hz * t)
    sound += np.random.default_rng(1).normal(0, 30, len(sound))
    file = io.BytesIO()
    with wave.open(file, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(sound.astype("<i2").tobytes())
    file.seek(0)
    env, block_s = envelope(file)
    r = measure(onsets(env, block_s), 2)
    assert r and r["beats"] == 19 and r["short"] == 0 and r["extra"] == 0, r
    assert all(abs(r[k] - 12) <= 1 for k in ("median", "p95", "largest")), r
    assert abs(r["slope"]) < 2, r
    print("Self-check passed: two clicks 12 ms apart read as", f"{r['median']:.0f} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("recording", nargs="?")
    parser.add_argument("--devices", type=int, default=2)
    parser.add_argument("--self-check", action="store_true")
    args = parser.parse_args()
    if args.self_check:
        return self_check()
    if not args.recording:
        parser.error("give a recording, or --self-check")
    r = measure(onsets(*read(args.recording)), args.devices)
    if not r:
        sys.exit("No beat with two clicks was found. Are both devices audible in the recording?")
    return report(r)


if __name__ == "__main__":
    sys.exit(main())
