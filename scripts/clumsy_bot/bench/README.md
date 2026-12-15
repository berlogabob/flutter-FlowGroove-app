# Model championship for the clumsy-user bot

Compares local (or any OpenAI-compatible) vision models on the job the bot gives them, on
the same screens with the same prompts.

- **30 action tasks**: one bot step each, from the 7 singer roles and the 4 live-jam roles
  (`tasks.py`). The model gets the bot's own system prompt, the role, goal and history, the
  screenshot and the UI element list, and must tap the right thing (by id or by x/y).
- **14 read tasks**: a question about the screenshot ("What key and BPM is this song in?").
  Tests whether the model really reads the screen.
- Two prompt variants for the action tasks: `bot` (exactly what the bot sends today) and
  `sized` (adds the image size and asks for tap by id). The gap between them shows whether
  the bot prompt needs that fix for a given model.

Scored per attempt: correct, clean JSON (the reply is one JSON object), usable JSON (after
stripping thinking and code fences), tap by id, "would hit if the x/y were on a 0-1000 scale",
and seconds per answer.

## Frames

The screens come from the design render test, so every machine gets the same pictures:

```sh
RENDER_OUT=build/bench_frames RENDER_PNG=1 flutter test test/design_render/render_test.dart
```

(Only `lab_recording_sheet` fails without a microphone; the bench does not use it.)
`build/` is not committed, and neither are the frames: the public repo keeps no screenshots.

## Run

One model at a time on the same server, same quantisation class:

```sh
uv run --no-project scripts/clumsy_bot/bench/bench.py --frames build/bench_frames --check
uv run --no-project scripts/clumsy_bot/bench/bench.py --frames build/bench_frames \
    --base http://localhost:8888/v1 --model <id> --label <name> --rounds 3 --variant both
uv run --no-project scripts/clumsy_bot/bench/bench.py --report
```

Results append to `bench/results/<label>.jsonl` (not committed). `--only <task ids>` runs a
quick smoke test. One full run per model is 3 x (60 action + 14 read) = 222 calls.

Quality comes first: pick the model with the most correct answers on `bot` and `sized`;
use speed only to break a tie.
