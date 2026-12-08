# claude_code_effort_levels

What `--effort` changes in the request Claude Code sends, for each level and each model, on 2.1.332 and on 2.1.112 (the version the VisionFive 2 runs), and what happens to a level the flag doesn't list (`ultra`). Run on 8 Dec 2026 against the stand-in API, and on 9 Dec for the 5.x models and Opus 4.7 on 2.1.326, the version enspyr-syd runs (aarch64, checked with `claude --version` there). Experiment 43 in [experimental-results.md](../experimental-results.md). Asked for by claude_code_driver, which wants an effort on `ClaudeCodeSetup`.

## Method

`run.sh <version> <model> <effort> <port>` replays `raw/say_ok.json` ("Say ok.", no tools) once with that model, through [`../probes/bin/replay_scenario.dart`](../probes/bin/replay_scenario.dart), which now passes `EFFORT` as `--effort`. The stand-in API now logs each request's `anthropic-beta` header beside its body. `new` is 2.1.332, the Mac's `claude`. `old` is 2.1.112's `cli.js` from npm, run with node and the probe's `OLD=1` flags. `run_all.sh` runs every model with no flag, each of the five levels, and `ultra`, and then passes `low`, `max` and `ultra` through `CLAUDE_CODE_EFFORT_LEVEL` in place of the flag, for Opus 4.7 and Opus 5.5. The 2.1.326 runs used `run.sh new` with `CLAUDE` set to the darwin-arm64 binary from `npm pack @anthropic-ai/claude-code-darwin-arm64@2.1.326`, for no flag, `low`, `medium` and `max`, and their files are in `raw/2.1.326/`.

Files: `raw/<version>/<model>.<effort>.api.jsonl` holds the request bodies and headers, and `raw/<version>/<model>.<effort>.out.jsonl` holds claude's stdout, with a `.env` before the extension for the variable runs. The request is the first line whose path is `/v1/messages`.

## Results

**Effort travels as `output_config.effort`, with the beta `effort-2025-11-24`, and only to models Claude Code thinks take it.** Those models also get `thinking: {type: adaptive}`. Other models get a fixed `thinking: {type: enabled, budget_tokens: 31999}`, no `output_config` and no effort beta, whatever the flag says.

`output_config.effort` sent, by model and `--effort` ("-" for none sent):

| model | version | none | low | medium | high | xhigh | max |
|---|---|---|---|---|---|---|---|
| Haiku 4.5, Sonnet 4.5 | both | - | - | - | - | - | - |
| Opus 4.6 | both | high | low | medium | high | **high** | max |
| Opus 4.7 | both | **xhigh** | low | medium | high | xhigh | max |
| Opus 4.7 | 2.1.326 | **xhigh** | low | medium | | | max |
| Haiku 5.5, Sonnet 5.5, Opus 5.5 | 2.1.332 | **medium** | low | medium | high | xhigh | max |
| Haiku 5.5, Sonnet 5.5, Opus 5.5 | 2.1.326 | **medium** | low | medium | | | max |
| Haiku 5.5, Sonnet 5.5, Opus 5.5 | 2.1.112 | - | - | - | - | - | - |
| Fable 5.2 | 2.1.332 | **medium** | low | medium | high | xhigh | max |
| Fable 5.2 | 2.1.326 | **medium** | low | medium | | | max |
| Fable 5.2 | 2.1.112 | **high** | low | medium | high | **high** | max |

1. **The default differs by model**: `high` on Opus 4.6, `xhigh` on Opus 4.7, `medium` on the 5.x models on 2.1.332. No flag means "this model's default", not one fixed level.
2. **A level a model lacks is lowered without a word.** Opus 4.6 (both versions) and Fable 5.2 (2.1.112) send `xhigh` as `high`. Nothing on stderr says so.
3. **On 2.1.112, the effort flag does nothing for Haiku 5.5, Sonnet 5.5 and Opus 5.5.** That version doesn't know them, so they get the old fixed thinking budget. Fable 5.2 does take effort there. 2.1.326 already knows them and sends effort as 2.1.332 does, so this affects only the VisionFive 2, not enspyr-syd. Blank cells in the 2.1.326 rows were not run.
4. **`ultra` differs by version.** 2.1.112 refuses it and exits 1 before any request: `error: option '--effort <level>' argument 'ultra' is invalid. It must be one of: low, medium, high, xhigh, max`. 2.1.332 says on stderr `Warning: Unknown --effort value 'ultra' — ignoring it and using the default effort. Valid values: low, medium, high, xhigh, max.`, and sends the model's default.
5. **`CLAUDE_CODE_EFFORT_LEVEL` sends the same as the flag** for `low` and `max`, on both versions. Through the variable, `ultra` is ignored on both versions with nothing on stderr, and the default is sent.

## What changed in the runner

`ClaudeCodeSetup.effort`, a `ClaudeCodeEffort` of the flag's five levels or null for the model's default, is passed as `--effort`. It is part of the setup's equality, so a `claude` started at one effort is never taken for a setup with another. `ultra` can't be built: on 2.1.112 it would stop `claude` from starting.

## Not checked

- What the real API does with each level. The stand-in shows only what Claude Code sends.
- Models other than these eight, and versions other than these three. On 2.1.326, `high`, `xhigh`, `ultra`, the variable, and the models before Opus 4.7.
- Whether a resumed or kept `claude` can change its effort mid-session. The runner never asks it to.

## Scrub

Temp paths, and the project folder names Claude Code builds from them, are `<tmp>`. `device_id` values are `<device>`. No line carries an account id, an email or a token; session ids are random per run.
