#!/usr/bin/env python3
"""Model championship for the clumsy-user bot: same screens, same prompts, scored answers.

    uv run --no-project scripts/clumsy_bot/bench/bench.py --frames <render dir> \
        --base http://localhost:8888/v1 --model <id> --label qwen4 --rounds 3 --variant both
    uv run --no-project scripts/clumsy_bot/bench/bench.py --report

Frames: run the design render test once (see README.md); it writes <frame>@dark-412-1.00.png/.json.
Action tasks use the bot's own system prompt (bot.SYSTEM) and step prompt. Variant "bot" is the
prompt as the bot sends it today; variant "sized" adds the image size and asks for tap by id.
Results go to results/<label>.jsonl (one line per task attempt); --report prints the tables.
Only the standard library is used.
"""
import argparse, base64, json, re, statistics, struct, sys, time, urllib.request
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))
from roles import ROLES  # noqa: E402
import tasks as T  # noqa: E402

SYSTEM = None  # bot.SYSTEM, loaded lazily so the bench does not need adb
LOGICAL_W = 412
ICON = {"iconbtn": 48, "fab": 56, "checkbox": 40, "switch": 48}


def bot_system():
    global SYSTEM
    if SYSTEM is None:
        src = (HERE.parent / "bot.py").read_text(encoding="utf-8")
        SYSTEM = re.search(r'SYSTEM = """(.*?)"""', src, re.S).group(1)
    return SYSTEM


READ_SYSTEM = ("You look at one phone screenshot and answer a question about what it shows. "
               'Answer with ONE JSON object only: {"answer": "<short answer>"}')


def frame(frames, name):
    png = next(frames.glob(f"{name}@dark-412-1.00.png"))
    tree = json.loads(png.with_suffix(".json").read_text(encoding="utf-8"))
    w, h = struct.unpack(">II", png.read_bytes()[16:24])
    return png, tree, w, h


def elements(tree):
    """The bot's UI list, built from the render tree: texts with a box, plus unlabeled icon controls."""
    els = [dict(label=t["v"].replace("\n", " ")[:60], x=t["x"], y=t["y"], w=t["w"], h=t["h"])
           for t in tree["texts"] if not t.get("offscreen")]
    for k in tree["kinds"]:
        if k["kind"] in ICON:
            s = ICON[k["kind"]]
            els.append(dict(label=None, kind=k["kind"], x=k["x"], y=k["y"], w=s, h=s))
    els.sort(key=lambda e: (e["y"], e["x"]))
    return els


def target_rects(task, tree):
    rects = []
    for t in task["targets"]:
        if "rect" in t:
            rects.append(t["rect"])
            continue
        hits = [x for x in tree["texts"] if not x.get("offscreen") and
                (x["v"] == t["text"] or x["v"].startswith(t["text"]))]
        if len(hits) <= t["nth"]:
            raise SystemExit(f"{task['id']}: target text {t['text']!r} not in frame {task['frame']}")
        x = hits[t["nth"]]
        rects.append([x["x"], x["y"], x["w"], x["h"]])
    return rects


def inside(px, py, rects, pad=10):
    return any(x - pad <= px <= x + w + pad and y - pad <= py <= y + h + pad for x, y, w, h in rects)


def call(base, model, system, prompt, png, max_tokens, key):
    img = base64.b64encode(png.read_bytes()).decode()
    body = {"model": model, "temperature": 0.4, "max_tokens": max_tokens, "messages": [
        {"role": "system", "content": system},
        {"role": "user", "content": [{"type": "text", "text": prompt},
                                     {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{img}"}}]}]}
    headers = {"Content-Type": "application/json"}
    if key:  # some local servers (Unsloth Studio) reject any bearer token they did not issue
        headers["Authorization"] = f"Bearer {key}"
    req = urllib.request.Request(f"{base.rstrip('/')}/chat/completions", json.dumps(body).encode(), headers)
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=900) as r:
        d = json.load(r)
    ch = d["choices"][0]
    return ch["message"].get("content") or "", time.time() - t0, d.get("usage") or {}, ch.get("finish_reason")


def parse(text):
    """(object or None, how): 'clean' = the reply is one JSON object; 'repaired' = found after
    stripping thinking or code fences; 'failed' otherwise."""
    s = text.strip()
    try:
        return json.loads(s), "clean"
    except Exception:
        pass
    s = re.sub(r"<think>.*?</think>", "", s, flags=re.S)
    s = re.sub(r"```(?:json)?", "", s)
    for m in re.finditer(r"\{", s):  # first balanced object that parses
        depth = 0
        for i in range(m.start(), len(s)):
            depth += {"{": 1, "}": -1}.get(s[i], 0)
            if depth == 0:
                try:
                    return json.loads(s[m.start():i + 1]), "repaired"
                except Exception:
                    break
    return None, "failed"


def action_prompt(task, els, w, h, dpr, variant):
    role = ROLES[task["role"]]
    listing = "\n".join(f"[{i}] {e['label'] or '(no label) ' + e.get('kind', '')} "
                        f"@{round((e['x'] + e['w'] / 2) * dpr)},{round((e['y'] + e['h'] / 2) * dpr)}"
                        for i, e in enumerate(els))
    p = (f"ROLE: {role['persona']}\n\nGOAL: {task['goal']}\n\n"
         "This is one step of a longer test: make no deliberate mistake in this step.\n\n"
         f"STEP {len(task['history'].splitlines()) + 1}. HISTORY:\n{task['history']}\n\n"
         f"UI ELEMENTS:\n{listing}")
    if variant == "sized":
        p += (f"\n\nThe screenshot is {w}x{h} pixels; tap_xy uses pixels of this image, not a 0-1000 scale. "
              "Tap by element id whenever the element is in the list.")
    return p


def score_action(task, obj, els, rects, dpr, w, h):
    a = (obj or {}).get("action") or {}
    t = a.get("type")
    out = dict(type=t, hit=False, hit_if_norm=False, used_id=False)
    if t == "tap" and isinstance(a.get("id"), int) and 0 <= a["id"] < len(els):
        e = els[a["id"]]
        out.update(used_id=True, hit=inside(e["x"] + e["w"] / 2, e["y"] + e["h"] / 2, rects))
    elif t == "tap_xy":
        try:
            x, y = float(a["x"]), float(a["y"])
        except Exception:
            return out
        out["hit"] = inside(x / dpr, y / dpr, rects)
        out["hit_if_norm"] = inside(x / 1000 * w / dpr, y / 1000 * h / dpr, rects)
    elif t == "type":  # typing straight into a focused field counts only for field targets
        out["hit"] = False
    return out


def run(a):
    frames = Path(a.frames)
    out = HERE / "results"
    out.mkdir(exist_ok=True)
    log = (out / f"{a.label}.jsonl").open("a", encoding="utf-8")
    variants = ["bot", "sized"] if a.variant == "both" else [a.variant]
    only = set(a.only.split(",")) if a.only else None
    for rnd in range(1, a.rounds + 1):
        for variant in variants:
            for task in T.ACTION:
                if only and task["id"] not in only:
                    continue
                png, tree, w, h = frame(frames, task["frame"])
                dpr = w / LOGICAL_W
                els, rects = elements(tree), target_rects(task, tree)
                rec = dict(label=a.label, model=a.model, round=rnd, kind="action", variant=variant, task=task["id"],
                           group="singer" if task["role"].startswith("singer") else "jam")
                try:
                    text, secs, usage, fin = call(a.base, a.model, bot_system(), action_prompt(task, els, w, h, dpr, variant),
                                                  png, a.max_tokens, a.key)
                    obj, how = parse(text)
                    rec.update(secs=round(secs, 2), usage=usage, finish=fin, json=how,
                               **score_action(task, obj, els, rects, dpr, w, h),
                               findings=len((obj or {}).get("findings") or []), reply=text[-1500:])
                except Exception as e:
                    rec.update(error=str(e)[:300], json="failed", hit=False)
                log.write(json.dumps(rec, ensure_ascii=False) + "\n"); log.flush()
                print(f"r{rnd} {variant:5} {task['id']:24} hit={rec.get('hit')} json={rec.get('json')} {rec.get('secs')}s", flush=True)
        for task in T.READ:
            if only and task["id"] not in only:
                continue
            png, tree, w, h = frame(frames, task["frame"])
            rec = dict(label=a.label, model=a.model, round=rnd, kind="read", variant="read", task=task["id"], group="read")
            try:
                text, secs, usage, fin = call(a.base, a.model, READ_SYSTEM, task["q"], png, a.max_tokens, a.key)
                obj, how = parse(text)
                ans = str((obj or {}).get("answer", ""))
                norm = lambda s: re.sub(r"\s+", " ", s.lower())
                rec.update(secs=round(secs, 2), usage=usage, finish=fin, json=how, answer=ans[:300],
                           hit=all(norm(x) in norm(ans) for x in task["expect"]))
            except Exception as e:
                rec.update(error=str(e)[:300], json="failed", hit=False)
            log.write(json.dumps(rec, ensure_ascii=False) + "\n"); log.flush()
            print(f"r{rnd} read  {task['id']:24} hit={rec.get('hit')} {rec.get('secs')}s", flush=True)


def report():
    rows = [json.loads(l) for f in sorted((HERE / "results").glob("*.jsonl")) for l in f.open(encoding="utf-8")]
    by = defaultdict(list)
    for r in rows:
        by[(r["label"], r["variant"])].append(r)
    pct = lambda xs: f"{100 * sum(xs) / len(xs):.0f}%" if xs else "-"
    print("| Model | Variant | Tasks | Correct | Singer | Jam | Clean JSON | Usable JSON | Tap by id | "
          "Would hit on 0-1000 | Median s | p90 s | Errors |")
    print("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for (label, variant), rs in sorted(by.items()):
        secs = sorted(r["secs"] for r in rs if "secs" in r)
        print(f"| {label} | {variant} | {len(rs)} | {pct([r['hit'] for r in rs])} | "
              f"{pct([r['hit'] for r in rs if r['group'] == 'singer'])} | {pct([r['hit'] for r in rs if r['group'] == 'jam'])} | "
              f"{pct([r.get('json') == 'clean' for r in rs])} | {pct([r.get('json') != 'failed' for r in rs])} | "
              f"{pct([r.get('used_id', False) for r in rs if r['kind'] == 'action'])} | "
              f"{pct([r.get('hit') or r.get('hit_if_norm', False) for r in rs if r['kind'] == 'action'])} | "
              f"{statistics.median(secs) if secs else '-'} | {secs[int(len(secs) * .9) - 1] if secs else '-'} | "
              f"{sum('error' in r for r in rs)} |")
    print("\nPer task (correct / attempts):")
    tasks = sorted({r["task"] for r in rows})
    labels = sorted(by)
    print("| Task | " + " | ".join(f"{l} {v}" for l, v in labels) + " |")
    print("|---|" + "---|" * len(labels))
    for t in tasks:
        cells = []
        for k in labels:
            rs = [r for r in by[k] if r["task"] == t]
            cells.append(f"{sum(r['hit'] for r in rs)}/{len(rs)}" if rs else "")
        print(f"| {t} | " + " | ".join(cells) + " |")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--frames", help="directory with the render test's PNG + JSON frames")
    p.add_argument("--base", default="http://localhost:8888/v1")
    p.add_argument("--key", default="", help="bearer token; empty sends none")
    p.add_argument("--model")
    p.add_argument("--label", help="name for this model in the results")
    p.add_argument("--rounds", type=int, default=3)
    p.add_argument("--variant", default="both", choices=["bot", "sized", "both"])
    p.add_argument("--max-tokens", type=int, default=4096)
    p.add_argument("--only", help="comma-separated task ids (for a smoke test)")
    p.add_argument("--report", action="store_true")
    p.add_argument("--check", action="store_true", help="check every target resolves in the frames, no model calls")
    a = p.parse_args()
    if a.report:
        return report()
    frames = Path(a.frames)
    if a.check:
        for task in T.ACTION:
            _, tree, w, h = frame(frames, task["frame"])
            print(task["id"], target_rects(task, tree), len(elements(tree)), "elements")
        for task in T.READ:
            frame(frames, task["frame"])
        return print(f"ok: {len(T.ACTION)} action + {len(T.READ)} read tasks")
    run(a)


if __name__ == "__main__":
    main()
