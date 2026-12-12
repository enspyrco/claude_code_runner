# claude_code_signed_out_lines

What Claude Code prints when nobody is signed in, and whether that failure can arrive while the runner is still appending messages. Run on 12 Dec 2026 on Claude Code 2.1.332. Experiment 45 in [experimental-results.md](../experimental-results.md).

Runner 0.3.0 reads an `is_api_error_message` line that arrives before the last message is written as `ApiFailed(asked: false)`, not as the `askedBeforeEveryMessage` alarm. The reason given was that Claude Code's schema says some failures are raised before any request is sent, and "not signed in" was the example. Until now its test used a line written by hand.

## Method

Both runs give claude an empty home and config folder and no credential: no `ANTHROPIC_API_KEY`, no `CLAUDE_CODE_OAUTH_TOKEN`, no `ANTHROPIC_BASE_URL`.

- `plain`: `claude -p "say hi" --output-format stream-json --verbose`, under `env -i` with only `PATH`, `HOME` and `CLAUDE_CONFIG_DIR`.
- `planted`: `raw/planted.json` through [`../probes/bin/replay_scenario.dart`](../probes/bin/replay_scenario.dart) with `SIGNED_OUT=1 STEP=1`, the runner's flags and its stdin lines: a user message with `shouldQuery: false`, an assistant message with an id, then the question. `STEP=1` waits for the first one's acknowledgement before writing the next, as the runner does.

## Files

| file | what |
|---|---|
| `raw/plain.out.jsonl` | claude's stdout for `plain` |
| `raw/planted.json` | the scenario for `planted` |
| `raw/planted.out.jsonl` | claude's stdout for `planted`, with the replay's own `WROTE` and `EXIT` lines |

## Findings

**1. Not signed in is a category, not a cause.** Both runs end in a synthetic assistant line (`model: "<synthetic>"`, `is_api_error_message: true`) with `error: "authentication_failed"` and the text "Not logged in · Please run /login", and no `api_error`, `api_error_status` or `api_error_type`. The `result` has `is_error: true`, `terminal_reason: "api_error"` and, oddly, `subtype: "success"`. A rejected credential (experiment 44's `unauthorised`) has the same category with status 401; the missing status is what says no request was sent.

**2. The sign-in is checked only when the model is asked.** In `planted`, the `shouldQuery: false` message is acknowledged as usual, by a `result` with `num_turns: 0` and `is_error: false`. The failure follows the question, after a second `init` and a `status: requesting` line. So a signed-out claude gives `ApiFailed(asked: true)`, never `asked: false`.

**3. The runner reads it.** The `planted` lines after the acknowledgement, fed to runner 0.3.1 through `FakeClaude` after two planted messages, end in `ApiFailed(category: authenticationFailed, cause: null, status: null, asked: true)`, kind `setup`, with no alarm. `test/api_error_lines_test.dart` replays them.

## Unchecked

- The other failures the schema says are raised before a request is sent (`gateway_signin_required`, `gateway_session_expired`, `stored_login_refused`, `oauth_refresh_store_refused`). Each likely needs the same question to be asked, but none was run.
- A signed-in claude whose credential is refused while messages are appended. A `shouldQuery: false` line sends no request, so there is nothing to refuse.
- Other Claude Code versions.
