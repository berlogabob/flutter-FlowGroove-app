#!/usr/bin/env python3
"""Clumsy-user test bot: an LLM drives the app on an Android device as one tester role.

Each step: dump the screen (screenshot + accessibility nodes), ask the model for one
action as JSON, do it with adb. The model also reports findings (bugs, UX snags).
Roles and their mistakes come from docs/testing/live-jam-test-roles.md (see roles.py).

    uv run scripts/clumsy_bot/bot.py --role drummer --serial emulator-5556
    uv run scripts/clumsy_bot/bot.py --role newcomer --link http://10.0.2.2:8765/#/live?s=ID

Model backends (--backend): "claude" runs the local `claude` CLI; "openai" calls any
OpenAI-compatible /v1/chat/completions endpoint (BOT_OPENAI_BASE, BOT_OPENAI_KEY).
Only for the Firebase emulator build: it refuses an app that is not on the emulators.
"""
import argparse, base64, datetime, html, json, os, re, subprocess, sys, time, urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from roles import ROLES, SINGER_ROLES  # noqa: E402,F401

ADB = os.environ.get("ADB") or str(Path.home() / "Library/Android/sdk/platform-tools/adb")
APP = "com.flowgroove.app"
CHROME = "com.android.chrome"


class Device:
    def __init__(self, serial):
        self.serial = serial

    def adb(self, *a, text=True):
        return subprocess.run([ADB, "-s", self.serial, *a], capture_output=True, text=text)

    def nodes(self):
        for _ in range(4):
            self.adb("shell", "uiautomator", "dump", "/sdcard/u.xml")
            x = self.adb("shell", "cat", "/sdcard/u.xml").stdout
            if "<hierarchy" in x:
                break
            time.sleep(1.5)
        else:
            return []
        out = []
        for m in re.finditer(r"<node [^>]*>", x):
            t = m.group(0)
            g = lambda k: (re.search(k + r'="([^"]*)"', t) or [None, ""])[1]
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
            label = html.unescape(g("content-desc") or g("text")).replace("\n", " | ")
            clickable = g("clickable") == "true" or g("class").endswith("EditText")
            if b and (label or clickable):
                x1, y1, x2, y2 = map(int, b.groups())
                if x2 > x1 and y2 > y1:
                    out.append(dict(label=label[:120], clickable=clickable, edit=g("class").endswith("EditText"),
                                    center=((x1 + x2) // 2, (y1 + y2) // 2)))
        return out

    def screenshot(self, path):
        path.write_bytes(self.adb("exec-out", "screencap", "-p", text=False).stdout)

    def tap(self, x, y):
        self.adb("shell", "input", "tap", str(x), str(y))

    def type(self, s):
        # adb input text: spaces must be %s; shell metacharacters escaped.
        self.adb("shell", "input", "text", re.sub(r"([\\'\"&|;<>()$`!*?#])", r"\\\1", s.replace(" ", "%s")))

    def key(self, k):
        self.adb("shell", "input", "keyevent", k)

    def scroll(self, direction):
        y1, y2 = (1700, 700) if direction == "down" else (700, 1700)
        self.adb("shell", "input", "swipe", "540", str(y1), "540", str(y2), "400")

    def open_url(self, url):
        self.adb("shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", url, CHROME)

    def start_app(self, fresh):
        self.adb("shell", "am", "force-stop", APP)
        if fresh:
            self.adb("shell", "pm", "clear", APP)
        self.adb("logcat", "-c")
        self.adb("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity")
        # Trust boundary: never drive a build that talks to the real backend.
        for _ in range(30):  # a first launch after install can take a while
            time.sleep(2)
            if "Using Firebase emulators" in self.adb("logcat", "-d", "-s", "flutter").stdout:
                time.sleep(4)
                return
        sys.exit("Refusing: the app on this device is not built with USE_FIREBASE_EMULATOR=true.")

    def fresh_chrome(self):
        self.adb("shell", "pm", "clear", CHROME)


# ---- model backends -------------------------------------------------------

SYSTEM = """You are a usability tester playing one role, driving an Android phone step by step.
Each turn you get the role, the history, the current screen (screenshot + numbered UI elements)
and you answer with ONE JSON object, nothing else:
{"thought": "<what you see and want, one or two sentences>",
 "action": {"type": "tap", "id": <element number>}
         | {"type": "tap_xy", "x": <px>, "y": <px>}
         | {"type": "type", "text": "<text>"}      (types into the focused field; tap the field first)
         | {"type": "clear"}                       (empties the focused field, like select-all + delete)
         | {"type": "back"} | {"type": "enter"} | {"type": "scroll", "dir": "down"|"up"}
         | {"type": "wait", "seconds": <1-10>}
         | {"type": "open_url", "url": "<the role's link only>"}
         | {"type": "done", "success": true|false, "summary": "<how the role's goal went>"},
 "mistake": true|false,   (true when this step is one of the role's deliberate mistakes)
 "findings": [{"severity": "bug"|"ux"|"nit", "title": "<short>", "detail": "<what happened, where, expected vs actual>"}]}
Act like a real, slightly clumsy person in this role: do not use knowledge of the app's code.
Report a finding only once, when you see it: crashes, wrong data, dead ends, confusing labels,
missing feedback, slow loading, text cut off, things you could not find. Empty list if none.
This is a local test build: ignore the red "emulator mode" banner and do not use Google sign-in
(it is not set up locally); neither is a finding.
Screenshot pixels match the phone's tap coordinates. Prefer "tap" by id when the element is listed."""


def extract_json(text):
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        raise ValueError(f"no JSON in model reply: {text[:200]}")
    return json.loads(m.group(0))


def ask_claude(prompt, image, model):
    cmd = ["claude", "-p", f"First read the screenshot {image} with the Read tool.\n\n{prompt}",
           "--tools", "Read", "--allowedTools", "Read", "--strict-mcp-config", "--setting-sources", "",
           "--disable-slash-commands", "--no-session-persistence", "--system-prompt", SYSTEM,
           "--model", model, "--output-format", "json"]
    r = subprocess.run(cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL, cwd=image.parent, timeout=300)
    d = json.loads(r.stdout)
    return d["result"], d.get("total_cost_usd", 0)


def ask_openai(prompt, image, model):
    # shortcut: sends the full-size PNG; downscale if the local vision model is slow or caps image size.
    base = os.environ.get("BOT_OPENAI_BASE", "http://localhost:8000/v1").rstrip("/")
    img = base64.b64encode(image.read_bytes()).decode()
    body = {"model": model, "temperature": 0.4, "messages": [
        {"role": "system", "content": SYSTEM},
        {"role": "user", "content": [{"type": "text", "text": prompt},
                                     {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{img}"}}]}]}
    headers = {"Content-Type": "application/json"}
    if os.environ.get("BOT_OPENAI_KEY"):  # Unsloth Studio rejects a bearer token it did not issue
        headers["Authorization"] = f"Bearer {os.environ['BOT_OPENAI_KEY']}"
    req = urllib.request.Request(f"{base}/chat/completions", json.dumps(body).encode(), headers)
    with urllib.request.urlopen(req, timeout=300) as resp:
        return json.load(resp)["choices"][0]["message"]["content"], 0


BACKENDS = {"claude": ask_claude, "openai": ask_openai}


# ---- the loop -------------------------------------------------------------

def run(role_name, serial, link, backend, model, max_steps, out_root, fresh=True):
    role = ROLES[role_name]
    dev = Device(serial)
    out = out_root / f"{datetime.datetime.now():%Y%m%d-%H%M%S}-{role_name}"
    out.mkdir(parents=True)
    if role["surface"] == "app":
        dev.start_app(fresh=role.get("fresh", fresh))
    else:
        dev.fresh_chrome()
        dev.open_url(link)
        time.sleep(8)
    ask = BACKENDS[backend]
    history, findings, cost, result = [], [], 0.0, None
    log = (out / "log.jsonl").open("w")
    for step in range(1, max_steps + 1):
        shot = out / f"step{step:02d}.png"
        dev.screenshot(shot)
        nodes = dev.nodes()
        listing = "\n".join(f"[{i}] {'(field) ' if n['edit'] else ''}{n['label'] or '(no label)'}"
                            f"{' *' if n['clickable'] else ''} @{n['center'][0]},{n['center'][1]}"
                            for i, n in enumerate(nodes))
        prompt = (f"ROLE: {role['persona']}\n\nGOAL: {role['goal']}\n\nMISTAKES TO TRY (one at a time, then recover):\n"
                  + "\n".join(f"- {m}" for m in role["mistakes"])
                  + (f"\n\nYOUR LINK: {link}" if link else "")
                  + f"\n\nSTEP {step} of {max_steps}. HISTORY:\n" + ("\n".join(history[-12:]) or "(start)")
                  + f"\n\nUI ELEMENTS (* = tappable):\n{listing or '(none exposed; use tap_xy on the screenshot)'}")
        try:
            text, c = ask(prompt, shot, model)
            cost += c or 0
            d = extract_json(text)
        except Exception as e:  # a bad reply costs one step, not the run
            history.append(f"{step}: model error {e}")
            continue
        a = d.get("action") or {}
        for f in d.get("findings") or []:
            f.update(step=step, screenshot=shot.name)
            findings.append(f)
        log.write(json.dumps(dict(step=step, thought=d.get("thought"), action=a, mistake=d.get("mistake"),
                                  findings=d.get("findings")), ensure_ascii=False) + "\n")
        log.flush()
        t = a.get("type")
        desc = f"{step}: {t} " + json.dumps({k: v for k, v in a.items() if k != "type"}, ensure_ascii=False)
        if t == "tap" and isinstance(a.get("id"), int) and 0 <= a["id"] < len(nodes):
            dev.tap(*nodes[a["id"]]["center"]); desc += f" ({nodes[a['id']]['label'][:40]})"
        elif t == "tap_xy":
            dev.tap(int(a["x"]), int(a["y"]))
        elif t == "type":
            dev.type(str(a.get("text", "")))
        elif t == "clear":
            dev.adb("shell", "input", "keycombination", "KEYCODE_CTRL_LEFT", "KEYCODE_A")
            dev.key("KEYCODE_DEL")
        elif t == "back":
            dev.key("KEYCODE_BACK")
        elif t == "enter":
            dev.key("KEYCODE_ENTER")
        elif t == "scroll":
            dev.scroll(a.get("dir", "down"))
        elif t == "wait":
            time.sleep(min(int(a.get("seconds", 3)), 10))
        elif t == "open_url":
            # Only the role's own (local) link: never let the model browse elsewhere.
            if link and str(a.get("url", "")).split("#")[0] == link.split("#")[0]:
                dev.open_url(a["url"])
            else:
                desc += " (refused: not the role's link)"
        elif t == "done":
            result = dict(success=bool(a.get("success")), summary=a.get("summary", ""))
            history.append(desc)
            break
        else:
            desc += " (invalid action)"
        history.append(desc + (" [mistake]" if d.get("mistake") else ""))
        time.sleep(1.5)
    log.close()
    report = dict(role=role_name, steps=len(history), result=result, findings=findings,
                  cost_usd=round(cost, 3), history=history)
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False))
    write_markdown(out, report)
    return report


def write_markdown(out, r):
    res = r["result"] or {"success": False, "summary": "Ran out of steps before finishing."}
    lines = [f"# Clumsy-user run: {r['role']}", "",
             f"Goal reached: {'yes' if res['success'] else 'no'}. {res['summary']}", "",
             f"Steps: {r['steps']}. Model cost: ${r['cost_usd']}.", "", "## Findings", ""]
    lines += [f"- **{f.get('severity', '?')}** (step {f['step']}, {f['screenshot']}): {f.get('title', '')}. "
              f"{f.get('detail', '')}" for f in r["findings"]] or ["None."]
    lines += ["", "## Steps", "", *[f"- {h}" for h in r["history"]]]
    (out / "report.md").write_text("\n".join(lines) + "\n")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--role", required=True, choices=sorted(ROLES))
    p.add_argument("--serial", default="emulator-5554")
    p.add_argument("--link", help="local follow link for web roles, e.g. http://10.0.2.2:8765/#/live?s=ID")
    p.add_argument("--backend", default=os.environ.get("BOT_BACKEND", "claude"), choices=sorted(BACKENDS))
    p.add_argument("--model", default=os.environ.get("BOT_MODEL", "sonnet"))
    p.add_argument("--max-steps", type=int, default=40)
    p.add_argument("--out", type=Path, default=Path(__file__).parent / "runs")
    a = p.parse_args()
    r = run(a.role, a.serial, a.link, a.backend, a.model, a.max_steps, a.out)
    print(json.dumps({k: r[k] for k in ("role", "steps", "result", "cost_usd")}, ensure_ascii=False))
    print(f"{len(r['findings'])} findings")


if __name__ == "__main__":
    main()
