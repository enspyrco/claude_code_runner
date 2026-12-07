# Changelog

## 0.2.1

- A seat over its limit is `Refused` from Claude Code's own message alone,
  whose `api_error` is `usage_limit_reached` and whose `api_error_params`
  carry the limits. It no longer needs a rejecting `rate_limit_event` before
  the error, so a refusal whose rate limit comes late, or not at all, is no
  longer a `Failed` run. When both come, the `rate_limit_event`'s limits are
  used, since only they say each window's use.

## 0.2.0

- Requires `checked_json` ^0.6.0. `JsonObject` appears in the public API
  (`OfferedTool.inputSchema`, a tool call's `input`), so callers move to
  checked_json 0.6.0 with it.
- A tool call whose input names a key twice now stops with "a key named
  twice in one object", without repeating the key the model wrote.

## 0.1.0

- First release: the part of `is_claude_code_driver` that runs Claude Code,
  with its own types and no intersyntactic in it.
- `runConversation`, `WaitingClaude` and `AnsweredClaude`, a typed
  `RunResult` (`Answered`, `ToolsProposed`, `Refused`, `Failed`,
  `DeadlineHit`), rate limits, thinking tokens, raw output, and the
  tokens-left line switch.
