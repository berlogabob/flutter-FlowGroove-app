# Clumsy-user test bot

An LLM plays the tester roles from `docs/testing/live-jam-test-roles.md` on Android
devices, makes the listed mistakes on purpose, and writes down bugs and UX snags.
It runs only against the local Firebase emulators.

## Setup (once per session)

```sh
firebase emulators:start --only auth,firestore,functions,storage   # needs Java 21+, functions/node_modules
flutter build apk --debug --dart-define=USE_FIREBASE_EMULATOR=true --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2
flutter build web --dart-define=USE_FIREBASE_EMULATOR=true --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2 -o build/web_emulator
python3 -m http.server 8765 --directory build/web_emulator
```

Boot two Android emulators and install the APK on both. On the follower device,
skip Chrome's first-run screens and turn off WebGL (Flutter web draws a blank page with the emulator GPU; without WebGL it falls back to the CPU renderer), and treat the local web origin as secure so browser storage works there:

```sh
adb -s emulator-5556 shell 'echo "_ --disable-fre --no-default-browser-check --no-first-run --disable-webgl --disable-webgl2 --unsafely-treat-insecure-origin-as-secure=http://10.0.2.2:8765" > /data/local/tmp/chrome-command-line'
adb -s emulator-5556 shell am set-debug-app --persistent com.android.chrome
```

## Run

```sh
uv run --no-project scripts/clumsy_bot/run_all.py                      # all roles, 40 steps each
uv run --no-project scripts/clumsy_bot/bot.py --role drummer --serial emulator-5556
```

`run_all.py` reseeds the emulator, runs the organizer on `--host` until the session is
live, then the drummer (app), outsider and newcomer (web link in Chrome) on `--follower`.
Each run writes `runs/<time>-<role>/` with a screenshot per step, `log.jsonl` and
`report.md`. `runs/` is not committed.

Safety: `bot.py` refuses an app build that does not log "Using Firebase emulators",
and the model may only open the role's own local link.

## Model

- `--backend claude` (default): the local `claude` CLI, model `--model sonnet`.
- `--backend openai`: any OpenAI-compatible endpoint with vision, for example a local model server:
  `BOT_OPENAI_BASE=http://<host>:<port>/v1 BOT_OPENAI_KEY=... --model <name>`.

`BOT_BACKEND` and `BOT_MODEL` set the defaults.

## Physical phone

Build the APK with `FIREBASE_EMULATOR_HOST=127.0.0.1`, forward the emulator ports over USB
(`adb -s <serial> reverse tcp:8080 tcp:8080`, the same for 9099, 5001, 9199 and 8765),
and pass `--serial <serial>`; use `--web http://127.0.0.1:8765` in `run_all.py`.
