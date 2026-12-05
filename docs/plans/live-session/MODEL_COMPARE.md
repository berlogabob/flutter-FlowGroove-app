# Local model comparison: ornith vs flint (live-session, 2026-12-05)

- **ornith:** `ollama/ornith-1.5:35b`, run by ollama behind Unsloth Studio.
- **flint:** `unsloth/flint-v1.1-GGUF`, quant UD-IQ2_XXS, run by Studio's llama.cpp; downloaded 2026-12-04.

Both got the same prompt through pi, one after the other on a clean tree. Each was verified the same way: test or analyzer, design-guard and the allowlist guard. The faster passing result was committed.

| Task | Kind | ornith | flint | Committed |
|---|---|---|---|---|
| L01 LiveTransport model | model code | pass 64 s | pass 547 s* | ornith |
| L02 LiveSession model | model code | pass 52 s** | pass 548 s* | ornith |
| L03 JSON round-trip test | test | fail: `const` misuse, twice (once before the prompt fix) | pass 228 s (an earlier run also fixed L02's real bug, but was rejected for editing outside the allowlist) | flint |
| L04 live clock | pure logic | pass 42 s** | fail: wrote nothing in 548 s | ornith |
| L05 live clock test | test | fail: called a `queuedId` parameter that doesn't exist | pass 183 s | flint |
| L06 clock offset | pure logic | fail (reason not logged, see I13) | pass 120 s | flint |
| L07 clock offset test | test | pass 81 s | pass 108 s | ornith |
| U01 move PulseDot to a shared widget | refactor, 2 files | pass 96 s | pass 448 s | ornith |

\* Flint had written the file early (about 174 s for L01 and 68 s for L02), then kept re-reading until the 540 s limit. From L03 on, the prompt says "stop when written".
\** These "passes" got through the broken analyzer gate (I11) without compiling. I fixed both by hand.

## Result

| | ornith | flint |
|---|---|---|
| Tasks that passed | 6 of 8 (2 of those didn't actually compile) | 7 of 8 |
| Clean passes | 4 of 8 | 7 of 8 |
| Test-writing tasks | 1 of 3 | 3 of 3 |
| Median time on passes | about 72 s | about 183 s (after the stop-prompt fix) |

Ornith is 2–4 times faster but makes Dart type and const mistakes. Most of these are in tests, and nothing but a real compile catches them. Flint is slower but more often correct. It needs "stop when the file is written" in the prompt, and it once strayed outside the allowlist to fix a real bug.

**Recommendation:** use flint as the default local model for tests and logic, with ornith first only for simple single-file model or refactor tasks. Compare mode doubles the wall time, so turn it off after this benchmark and use `pi_model` per task.
