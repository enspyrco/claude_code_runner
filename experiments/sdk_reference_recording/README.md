# sdk_reference_recording

How Anthropic's own client, the TypeScript Agent SDK, drives Claude Code, recorded line for line beside the runner asking the same question. Run on 12 Dec 2026 on Claude Code 2.1.332 and `@anthropic-ai/claude-agent-sdk` 0.3.346, against the stand-in API. Experiment 47 in [experimental-results.md](../experimental-results.md).

The runner is a Dart client for the same stdin/stdout protocol the SDK speaks, with a stricter contract: it plants a history, asks once and stops at the first tool calls, where the SDK lets Claude Code run the loop. Until now, what the official client does was read from type files and the binary. This records it, so each new Claude Code or SDK version can be rerun and diffed.

## Method

[`../probes/bin/recording_claude.dart`](../probes/bin/recording_claude.dart) stands in for `claude`. It starts the real one with the same arguments and environment, passes every line through, and writes a record: the arguments and environment it was given (secret-looking values and `PATH` blanked), then each `in`, `out` and `err` line with its time. The runner ends `claude` with SIGKILL, which can't be passed on, so the client starts a script that runs the recorder in the background; the recorder kills the real `claude` once the script is gone, and holds its stdin open until then, so the kill never reaches `claude` as the end of its input.

`run.sh <sdk|runner>` starts a fresh stand-in API whose first reply that offers tools calls `mcp__tools__read_note` twice and whose later replies say "done". A request offering no tools, such as a session title, is answered "done" and not counted. Then:

- `sdk`: [`sdk/ask.mjs`](sdk/ask.mjs) calls `query()` with the system prompt, model, a `read_note` tool on an SDK MCP server named `tools`, no built-in tools (`tools: []`), a `canUseTool` that allows everything, and an environment of only `PATH`, `HOME` and `CLAUDE_CONFIG_DIR`. Everything else is the SDK's default.
- `runner`: [`../probes/bin/ask_through_runner.dart`](../probes/bin/ask_through_runner.dart) asks runner 0.3.1 the same question with the same system prompt, model and tool, and `ClaudeCodeFlags.everyFlag`.

The SDK script is JavaScript because the SDK is; everything else is Dart. `sdk/node_modules` is not committed: `run.sh sdk` installs the pinned version.

## Files

| file | what |
|---|---|
| `raw/<side>.record.jsonl` | what passed between the client and `claude` |
| `raw/<side>.api.jsonl` | the requests the stand-in received |

## Findings

**1. Starting `claude`.** The SDK gives eight arguments: `--output-format stream-json --verbose --input-format stream-json --model=… --permission-prompt-tool=stdio --tools=`. No `-p`, no `--mcp-config`, no system prompt argument, no `--setting-sources`. The runner gives 25. The SDK adds `CLAUDE_CODE_ENTRYPOINT=sdk-ts`, `CLAUDE_AGENT_SDK_VERSION`, `CLAUDE_CODE_SDK_READS_SESSION_STATE=1` and `BUN_ENABLE_CRASH_REPORTING=0` to the environment.

**2. The SDK's first line is an `initialize` control request** carrying the system prompt and, for each SDK MCP server, its `initialize` result and its whole tool list (`sdkMcpServerManifests`). So `claude` never asks the SDK to list tools: the only MCP messages are the two `tools/call`s. Under the runner, `claude` asks the runner `initialize`, `notifications/initialized` and `tools/list` through `mcp_message`, and the runner asks `mcp_status` twice before writing the question. Claude Code's answer to `initialize` lists every command, skill and agent it has.

**3. The user line.** The SDK writes `{"type":"user","session_id":"","message":…,"parent_tool_use_id":null}`; the runner writes `{"type":"user","message":…}`. Claude Code takes both.

**4. Permission.** `claude` asks with `can_use_tool` (tool name, `mcp_server`, `display_name`, `permission_suggestions`, `tool_use_id`). The SDK answers `{"behavior":"allow","updatedInput":…,"toolUseID":…}`. The runner never answers, by design.

**5. Requests the SDK's defaults add.** A `GET /api/hello`; a session-title request that sends the question to the model on the side, under its own system prompt, with a JSON schema output; and a `DeferredToolPlaceholder` tool in every main request, with the betas `inline-tools-2026-09-15` and `advisor-tool-2026-03-01`. The runner's `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` and `ENABLE_TOOL_SEARCH=false` take these away; this is the first recording of what they take away under the SDK.

**6. The main request is otherwise the same:** model, `max_tokens`, adaptive thinking, effort `medium`, context management, the Agent SDK system prompt block and the caller's, cached alike, the same environment message. The billing header's entrypoint is `sdk-ts` for the SDK and `sdk-cli` for the runner. One difference with no known cause: the runner's request ends its environment message with `<total_tokens>15000000 tokens left</total_tokens>`; the SDK's has no such line.

**7. What `claude` prints back.** Under the SDK: `session_state_changed` lines marked `sdk_host_only` (from `CLAUDE_CODE_SDK_READS_SESSION_STATE`), whole `assistant` and `user` messages, and no stream events (the script didn't ask for partial messages). Under the runner: stream events, `ui_invalidate` and `status`.

## Unchecked

- Why the tokens-left line is missing under the SDK: the entrypoint, tool search, or the session-state switch.
- Whether the runner could start `claude` with an `initialize` request carrying its tool list, as the SDK does, in place of answering the MCP handshake and asking `mcp_status`.
- Planting, the runner's own territory: the SDK never writes `shouldQuery`, so there is nothing to compare.
- The stand-in's tool calls give `file_path`, not the schema's `name`, so the SDK's tool rejected both inputs. It changes nothing above.
- Other versions. The point is to rerun this on each one.
