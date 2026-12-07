# seat_calibration_prompt_floors

How many prompt tokens a near-empty call costs on each model, how exactly padding adds to that, and whether a context-degradation bench can control Claude Code's extra lines. Run on 6 Dec 2026 to calibrate a bench that fills a model's context to a set fraction and measures how answers degrade. Experiment 41 in [experimental-results.md](../experimental-results.md).

## Method

Nine real calls on seat 1, Claude Code 2.1.332 (Homebrew), through [`../probes/bin/replay_scenario.dart`](../probes/bin/replay_scenario.dart) with `STOP_AFTER=2` and `DEADLINE_SECONDS=240`. `raw/run_real.sh` is the exact command line. Every call ran with `CLAUDE_CODE_TOTAL_TOKENS_REMINDER=off` passed through, and all in one fixed working folder that was not a git repo.

The prompt total below is `input_tokens + cache_creation_input_tokens + cache_read_input_tokens` from the first `message_start`. The context window and output limit come from the `result` event's `modelUsage`.

Six more calls went to the stand-in API, to read the request bytes: the reminder switch on and off, three spellings of `CLAUDE_CODE_OVERRIDE_DATE`, and the lockstep scenario.

## Files

| files | what they are |
|---|---|
| `raw/scenarios/*.json` | the inputs, in `replay_scenario`'s format. `floor` is "Say ok." on Haiku; `floor_<model>` is the same on another model; `pad25k` and `pad50k` add filler; `lockstep` plants two past turns |
| `raw/runs/<name>.out.jsonl` | claude's stdout for each real call, to its `result`, then the probe's `WROTE` and `EXIT` lines. `EXIT -9` is the probe stopping claude after the answer |
| `raw/dry/api_<name>.log` | request bodies the stand-in API received. `envon` ran with `CLAUDE_CODE_TOTAL_TOKENS_REMINDER=off` set and `envoff` without it. `date_<value>` ran with `CLAUDE_CODE_OVERRIDE_DATE` set to that value |
| `raw/dry/out_<name>.jsonl` | claude's stdout for those stand-in calls |
| `raw/run_real.sh` | the command line for the real calls, as it ran from the driver's repo |

To rerun from this repo, set `P` in a copy of `run_real.sh` to `experiments/probes` and `C` to a new folder holding a copy of `raw/scenarios/` and an empty `runs/`. Never point `C` at `raw/`: the script writes its outputs to `$C/runs`.

## Results

1. **The floor for "Say ok." differs by model** and is steady on repeat:

   | model | prompt total | context window | output limit |
   |---|---|---|---|
   | claude-haiku-4-5 (3 runs) | 341, 341, 341 | 200,000 | 32,000 |
   | claude-opus-5-5 | 379 | 1,000,000 | 128,000 |
   | claude-sonnet-5-5 | 383 | 1,000,000 | 128,000 |
   | claude-fable-5-2 | 379 | 1,000,000 | 128,000 |

   None of these wrote or read the cache: they're below the smallest prompt the API caches.
2. **Padding adds exactly.** The filler is "The river keeps moving past the old stone bridge. " repeated, after "Say ok.\n\n".
   - `pad25k`, 2,250 repeats: 22,843 (10 input + 22,833 cache creation), the floor plus 22,502.
   - `pad50k`, 4,500 repeats: 45,343, the floor plus 45,002.

   Each repeat adds exactly 10 tokens, plus a fixed 2 once for the "\n\n" join: the two totals differ by exactly 22,500 = 2,250 × 10. Filling 70% of Haiku's window takes about 14,000 repeats.
3. **Planted turns reach the model** (`lockstep`). Two user/assistant pairs went in with `shouldQuery: false`, then the question. The prompt total was 382 and the reply was "Your name is Ada, and you drink green tea." The request carried user (with the environment note), assistant, user, assistant, user.
4. **`CLAUDE_CODE_TOTAL_TOKENS_REMINDER=off` works**, as experiment 37 found on 2.1.326. Between `envoff` and `envon`, the `<total_tokens>` block is the only difference apart from the per-run ids.
5. **`CLAUDE_CODE_OVERRIDE_DATE` does nothing on 2.1.332.** The name is in the binary, but `2027-01-15T09:00:00Z`, `1799999999000` and `January 15, 2027` all left "Today's date is 2026-12-06." unchanged. A plain `2027-01-15` was also tried that day, but its log wasn't kept. The date stays uncontrolled, as experiments 30 and 34 found for settings, so compare runs made on the same day.

## What the probe's flags change

The dry logs show what `replay_scenario` sends that a plain `claude -p` doesn't, and every item moves the floor:
- `--system-prompt-file` with an empty file. A system block still goes: a billing header line plus "You are a Claude agent, built on Anthropic's Claude Agent SDK."
- `--restricted --safe-mode`, `--permission-prompt-tool stdio`, `--disable-slash-commands`, `--no-session-persistence`, `--include-partial-messages`.
- An SDK MCP server with no tools, so `tools[]` is empty.
- Claude Code's environment note sits in the first user message and includes the working folder's path, so a different folder moves the floor by a few tokens.
- Haiku 4.5 requests went with thinking on (budget 31,999) and `max_tokens` 32,000. That adds nothing to the prompt total.

## Not checked

- The floor under any other flag set. The bench this calibrated had seen about 630 tokens with its own flags; these flags strip more, and nobody has run that set without the probe.
- Whether the 10-tokens-a-sentence rate holds on the 5.x models. Padding was measured on Haiku only.
- Holding the version still. Only keeping the Homebrew install at 2.1.332 did that; nothing stops an update.

## Scrub

The working folder is `<tmp>/dumb-zone-calibration-work` (it was a fixed folder under the home folder's `.cache`). Other home-folder paths in `run_real.sh` start `<home>/`, and the Claude projects folder, whose name is the home path spelled with dashes, is `<driver-project>`. `device_id` values, which sit inside the escaped `metadata.user_id` string of each dry request, are `<device>`. The nine real message ids and nine request ids are `msg_real_<n>` and `req_real_<n>`. No line carries an account id, an email or a token: `account_uuid` is empty in every request.
