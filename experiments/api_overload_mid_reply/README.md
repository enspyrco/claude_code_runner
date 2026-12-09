# api_overload_mid_reply

What Claude Code prints, and what it asks the API next, when the API answers `overloaded_error` part way through a reply. Run on 8 Dec 2026 on Claude Code 2.1.332, against the stand-in API. Experiment 42 in [experimental-results.md](../experimental-results.md), and https://github.com/enspyrco/claude_code_runner/issues/6.

The question came from the runner's reader. A second `message_start` after a message with no tool calls throws away the text so far and takes the new message as the answer, on the theory that Claude Code retries after an overload. Nobody had recorded that retry.

## Method

[`../probes/bin/stand_in_anthropic_api.dart`](../probes/bin/stand_in_anthropic_api.dart) takes an overload point as its fifth argument. Its first reply then fails at that point, and the replies after it follow the plan as usual. A failing stream ends with the API's own error event, `event: error` with `{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}`, and the HTTP case answers 529 with the same body. It also answers a request with `stream: false` with the whole message as JSON, because that's how Claude Code retries one case.

`run.sh <overload> <tag>` replays `raw/ask.json` (one user message, one `read_note` tool) through [`../probes/bin/replay_scenario.dart`](../probes/bin/replay_scenario.dart). `PLAN=calls=1` makes the reply after the failure propose two tool calls, and `TOOL=mcp__standin__read_note` has the model call the tool by the name Claude Code offers it under, so Claude Code asks for permission instead of rejecting an unknown tool. Calls are never permitted, so those runs end at `DEADLINE_SECONDS`.

## Files

Each case has `<case>.out.jsonl` (claude's stdout) and `<case>.api.jsonl` (the request bodies the stand-in received).

| case | where the first reply failed | the reply after it |
|---|---|---|
| `http529` | HTTP 529, before any stream | text "done" |
| `before-start` | the stream's first event is the error | text "done" |
| `after-start` | after `message_start` | text "done" |
| `after-text` | in a text block, after the delta "FIRST ATTEMPT TEXT" | text "done" |
| `after-block` | after that text block's `content_block_stop` | text "done" |
| `in-tool-mcp` | after the text block, in a `tool_use` block whose input had begun | text "done" |
| `after-block-mcp` | as `after-block` | two tool calls |
| `after-text-mcp` | as `after-text` | two tool calls |

## Results

**What Claude Code does depends on how much of the reply had arrived.** Three different repairs:

1. **Nothing but `message_start` arrived: it retries the stream.** For `http529` it prints `{"type":"system","subtype":"api_retry","attempt":1,"max_retries":10,"retry_delay_ms":586,"error_status":529,"error":"overloaded"}` and then the retry's stream. For `before-start` nothing shows on stdout at all. For `after-start` it prints its own `message_stop` for the failed attempt (no `message_delta` before it), then the retry's `message_start`. This is the only case that matches the runner's theory.
2. **Part of a block arrived, but no block finished: it retries without streaming** (`after-text`). It prints the partial text, then its own `content_block_stop` and `message_stop`. The second request has `stream: false`, and `max_tokens` drops from 128000 to 64000. The retry's reply then reaches stdout **only as `assistant` lines**, one per block, followed by `result`: no `message_start`, no text deltas, no stream events for its tool calls (`after-text-mcp`), and then the `can_use_tool` request. When the stand-in answered the non-streaming request with a stream, Claude Code's `result` said "This was the non-streaming retry of streaming request".
3. **At least one block finished: it keeps the finished blocks and asks the model to continue** (`after-block`, `in-tool-mcp`). The finished text block gets its `assistant` line, the half-built tool call is dropped without a line, and Claude Code prints its own `message_stop`. Then it prints a `user` line marked `"isSynthetic": true` and sends a new request whose messages end with the kept assistant text and a user message: `<system-reminder>Your response above was cut off mid-stream. Resume directly from where it stops — no apology, no recap. If none of it survived, answer the request from the start.</system-reminder>`. The second message continues the first, it doesn't replace it. Claude Code's own `result` holds only the second message's text ("done").

**Every abandoned attempt ends in a `message_stop` with no `message_delta` before it.** The API always sends `message_delta` with the stop reason before a real `message_stop`, so this is the one signal common to all three repairs.

## What the runner does with each

Each `out.jsonl` was replayed through the runner's reader (0.2.1) as a fake `claude`, with the tool renamed to the runner's MCP server:

| case | the run ends with | `onText` was given | |
|---|---|---|---|
| `http529`, `before-start`, `after-start` | Answered "done" | "done" | right |
| `after-text` | Answered "done" | "FIRST ATTEMPT TEXT" | the live text and the answer share nothing |
| `after-block` | Answered "done" | "FIRST ATTEMPT TEXTdone" | the answer drops the first half, which the second half continues |
| `in-tool-mcp` | Failed `toolsWithoutToolUse` | "FIRST ATTEMPT TEXT" | the dropped tool call was still collected when Claude Code's own `message_stop` came, so a repaired overload becomes a failure |
| `after-block-mcp` | ToolsProposed, text "Reading both." | both texts | the proposal's text drops the first half |
| `after-text-mcp` | DeadlineHit | "FIRST ATTEMPT TEXT" | the tool calls came only as `assistant` lines, which the reader doesn't read, so both sides wait until the deadline |

## Not checked

- What the real API sends. The stand-in sends the documented `error` event and keeps the connection open until it has written it; a real overload could instead drop the connection.
- Any version but 2.1.332, and a second overload during the repair.
- Whether a continuation can itself be cut short in a way that loses the kept blocks.

## Scrub

Temp paths are `<tmp>/` and `device_id` values are `<device>`. No line carries an account id, an email or a token; the session ids are random per run.

## What changed in the runner

0.2.2 reads a `message_stop` with no `message_delta` as an abandoned attempt. It follows a retry from the start, and calls the new `onTextRetracted` so a caller showing live text can drop it. It answers a text-only retry without streaming from Claude Code's `result`. It stops with `FailureReason.replyRepairedAfterOverload` on a continuation, or on a retry without streaming that calls tools: https://github.com/enspyrco/claude_code_runner/pull/9.
