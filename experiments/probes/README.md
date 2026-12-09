# claude_code_runner_probes

These are the programs the experiments use to see what Claude Code does. The package is never published. Run each program from this folder with `dart run bin/<program>.dart`.

| program | what it does |
|---|---|
| `stand_in_anthropic_api.dart <port> <log> <tool> [plain\|calls=N] [<overload>\|every:<failure>\|once:<failure>]` | A stand-in for the Messages API. It logs every request body and its `anthropic-beta` header, and streams a canned reply: two tool calls first, then "done", or text only with `plain`. With an overload point (`http529`, `before-start`, `after-start`, `after-text`, `after-block`, `in-tool`), the first reply fails there with `overloaded_error`. With `every:` and a failure (`overloaded`, `overloaded-in-stream`, `rate-limited`, `server-error`, `unauthorised`, `forbidden`, `model-not-found`, `bad-request`, `prompt-too-long`, `too-large`, `billing`, `max-tokens`), every request fails that way; with `once:`, only the first. A request with `stream: false` gets the reply as one JSON message. Point claude at it with `ANTHROPIC_BASE_URL`. |
| `capture_api_request.dart <dir>` | Saves each request body to `<dir>` and answers 400, so nothing reaches a model. |
| `replay_scenario.dart <scenario.json> <out.jsonl> <claude>` | Runs claude the way claude_code_driver did, writes a scenario's stdin lines (in lockstep with `STEP=1`), and stops at the reply. `EFFORT` is passed as `--effort`. |
| `resume_transcript_probe.dart <port> <out> <claude…>` | Plants a `--resume` transcript with tool calls, then sends a message on stdin. |
| `sdk_mcp_server_probe.dart <port> <claude…>` | Runs claude with the SDK MCP server that this program answers, and prints every event with its time. |

The probe that runs a whole tool loop through claude_code_driver, `tool_loop_through_driver.dart`, stays in [claude_code_driver's experiments](https://github.com/intersyntactic/claude_code_driver/tree/main/experiments), because it tests the driver.

`lib/` holds what several programs share:

- `stand_in_mcp_server.dart` answers Claude Code's MCP messages for the SDK server `standin`, the way claude_code_driver answered its own.
- `probe_switches.dart` reads the on/off switches: OLD, STEP, STATUS, PERM, NOSEARCH and BIG, each on when set to 1.

These programs were cleaned up to pass the lint rules on 29 Nov 2026, after most of the runs in this folder were recorded. Replaying [`../claude_code_note_placement/`](../claude_code_note_placement/) through the cleaned programs sent the same requests as the recorded runs, apart from the working-folder path.
