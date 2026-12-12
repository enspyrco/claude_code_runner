# claude_code_api_error_lines

What Claude Code prints when the API fails in a way its retries don't fix, and what the runner makes of it. Run on 9 Dec 2026 on Claude Code 2.1.332, against the stand-in API. Experiment 44 in [experimental-results.md](../experimental-results.md).

The runner turns every `result` with `is_error: true` into `FailureReason.claudeCodeError`, carrying Claude Code's text. The question was whether Claude Code says enough, in fields rather than words, to give each failure its own typed reason.

## Method

[`../probes/bin/stand_in_anthropic_api.dart`](../probes/bin/stand_in_anthropic_api.dart) takes `every:<failure>` as its fifth argument. Every request to `/v1/messages` then fails that way, so no retry can succeed. `once:<failure>` fails only the first request. The failures are HTTP statuses with the API's error body (`{"type":"error","error":{"type":…,"message":…}}`), plus two streams: `overloaded-in-stream` (an SSE `error` event and nothing else) and `max-tokens` (a text block "CUT SHORT" that stops for `max_tokens`).

`run.sh <fault> <tag>` replays `raw/ask.json` (one user message, one `read_note` tool, copied from experiment 42) through [`../probes/bin/replay_scenario.dart`](../probes/bin/replay_scenario.dart). `RETRIES=1` sets `CLAUDE_CODE_MAX_RETRIES=1`, so a run takes seconds. `overloaded-default-retries` was run without it to measure Claude Code's own retries.

Each `out.jsonl` was then fed, from the first line after init, to the runner (0.2.3) through the tests' `FakeClaude`.

## Files

Each case has `<case>.out.jsonl` (claude's stdout) and `<case>.api.jsonl` (the requests the stand-in received).

| case | the stand-in answered | requests |
|---|---|---|
| `overloaded` | 529 `overloaded_error` | 2 |
| `overloaded-default-retries` | as `overloaded`, with Claude Code's default retries | 11 |
| `overloaded-in-stream` | 200, a stream holding only an `error` event, `overloaded_error` | 3 |
| `rate-limited` | 429 `rate_limit_error`, no rate-limit headers | 2 |
| `server-error` | 500 `api_error` | 2 |
| `unauthorised` | 401 `authentication_error` | 2 |
| `forbidden` | 403 `permission_error` | 1 |
| `model-not-found` | 404 `not_found_error` | 2 |
| `bad-request` | 400 `invalid_request_error`, "text content blocks must be non-empty" | 3 |
| `prompt-too-long` | 400 `invalid_request_error`, "prompt is too long: …" | 1 |
| `too-large` | 413 `request_too_large` | 1 |
| `billing` | 400 `invalid_request_error`, "Your credit balance is too low…" | 1 |
| `max-tokens` | a reply cut short by `max_tokens`, every time | 4 |
| `once-max-tokens` | that reply once, then "done" | 2 |

## Results

**1. Every failure ends the same way: one synthetic `assistant` line, then a `result`.** The assistant line has `model: "<synthetic>"`, zero usage, `is_api_error_message: true`, and Claude Code's text as its one text block. The `result` has `subtype: success`, `is_error: true`, and that text as `result`. Before them, every retried failure prints `system`/`api_retry` lines with `error_status` and `error`.

**2. The fields on the two lines:**

| case | assistant `error` | `api_error_status` | `api_error_type` | `api_error` | result `terminal_reason` |
|---|---|---|---|---|---|
| `overloaded` | `server_error` | 529 | `overloaded_error` | | `api_error` |
| `overloaded-in-stream` | `unknown` | | | | `api_error` |
| `rate-limited` | `rate_limit` | 429 | `rate_limit_error` | | `api_error` |
| `server-error` | `server_error` | 500 | `api_error` | | `api_error` |
| `unauthorised` | `authentication_failed` | 401 | `authentication_error` | | `api_error` |
| `forbidden` | `authentication_failed` | 403 | `permission_error` | | `api_error` |
| `model-not-found` | `model_not_found` | 404 | `not_found_error` | | `api_error` |
| `bad-request` | `unknown` | 400 | `invalid_request_error` | | `api_error` |
| `prompt-too-long` | `invalid_request` | 400 | `invalid_request_error` | | `prompt_too_long` |
| `too-large` | `invalid_request` | 413 | `request_too_large` | | `image_error` |
| `billing` | `billing_error` | 400 | `invalid_request_error` | | `api_error` |
| `max-tokens` | `max_output_tokens` | | | `max_output_tokens` | `api_error` |

The `result` line repeats `api_error_status`, `api_error_type` and `api_error`, but **not `error`**. `billing` and `bad-request` look the same on the `result` line (400, `invalid_request_error`). Only the assistant line's `error` tells them apart.

**3. Claude Code's `error` is its own coarse category, and it doesn't follow the API's error type.** A 529 `overloaded_error` comes out as `server_error`, not `overloaded`. A 403 comes out as `authentication_failed`. An ordinary 400 is `unknown`. A 413 gets `terminal_reason: image_error` even with no image in the conversation. The 2.1.332 binary lists 13 values for `error`: `authentication_failed`, `oauth_org_not_allowed`, `account_on_hold`, `verification_required`, `billing_error`, `rate_limit`, `overloaded`, `invalid_request`, `model_not_found`, `server_error`, `unknown`, `max_output_tokens`, `cloud_credential_error`.

**4. `api_error` is the typed field, described for consumers but marked internal.** Its SDK schema in the binary opens the description of `api_error` with `@internal`, so it is no public promise, and describes it as the "Typed kind of the API error … for consumers that key on the cause instead of the message text (the text stays the fallback and may change)". It has 41 values, and the schema says to "treat an unknown value as absent". Among them: `usage_limit_reached` (which the runner already reads), `max_output_tokens`, `dlp_request_denied`, `safety_monitor_blocked`, `claude_code_version_too_old`, `no_response`, `connection_failed`, `stream_idle_timeout`, `model_requires_usage_credits` and `message_over_context_limit`. Plain HTTP failures from the API have no `api_error`; only `max-tokens` produced one here. `api_error_type` is documented as the body's own `error.type`, copied through unchecked, and `api_error_code` as the server's `error.details.error_code`.

**5. With default retries, an overload takes about three minutes to surface.** `overloaded-default-retries` made 11 requests over 173 s. The `api_retry` delays were 0.5, 1.1, 2.3, 4.4, 9.0, 16.7, 35.1, 33.0, 36.1 and 32.3 s, so the backoff is capped at about 35 s. A run whose deadline is shorter ends in `DeadlineHit` and never sees the error.

**6. An error inside the stream before `message_start` isn't read as an overload.** `overloaded-in-stream` got three attempts (`CLAUDE_CODE_MAX_RETRIES=1` didn't limit them), then `error: unknown` with "API returned an empty or malformed response (HTTP 200)". In experiment 42, the same stream as the *first* reply was retried quietly and succeeded.

**7. A reply cut short by `max_tokens` is continued, and the cut text is lost.** After the cut, Claude Code prints a synthetic user line, "Output token limit hit. Resume directly — no apology, no recap…", and sends the conversation back with the cut reply and that message, up to three times. That's why `max-tokens` made 4 requests before the error. In `once-max-tokens` the continuation finished, and Claude Code's `result` is only `"done"`. The "CUT SHORT" before it is in no `result`.

## What the runner does with each

Runner 0.2.3 gives every failure case `Failed(claudeCodeError)` with Claude Code's text as `why`. Nothing reads the fields.

`once-max-tokens` ends `Answered "done"`, which is what Claude Code says too. But `onText` was given "CUT SHORT" and then "done", with no retraction. The live text and the answer disagree, and the answer is missing its first part. `max-tokens` gave `onText` "CUT SHORT" four times before failing. This is the continuation case from experiment 42, arrived at another way. Experiment 42's continuation is now a failure (`replyRepairedAfterOverload`). This one still passes as a whole answer.

## Not checked

- What the real API sends for any of these. The bodies are the documented error shapes, not recordings of real responses.
- The connection failures (`connection_failed`, `no_response`, `stream_idle_timeout`): the stand-in always answers.
- Whether `api_error_code` ever appears, and `api_error_origin` off first-party.
- `cut: context_window`, the other way `max_output_tokens` arrives.
- Any version but 2.1.332.

## Scrub

Temp paths are `<tmp>/` and `device_id` values are `<device>`. The key is the stand-in's `sk-fake`. No line carries an account id, an email or a token.
