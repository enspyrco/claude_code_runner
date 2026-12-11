# Changelog

## 0.3.1

- A reply that stops for `max_tokens` or a full context window ends the run
  there, as `Answered` with `stop: AnswerStop.cutOff` and the text the
  model gave. Claude Code would otherwise ask the model to continue, with a
  user message of its own, and its result would hold only the
  continuation: 0.3.0 gave that continuation as a finished answer, though
  `onText` had been given both parts, and a kept `claude`'s history held a
  message `held` did not. Experiment 44's `once-max-tokens` and
  `max-tokens` recordings now end `Answered` with the cut text, where they
  ended `Answered` with only "done" and `ApiFailed(maxOutputTokens)`.

## 0.3.0

- A run whose API call fails in a way Claude Code's retries don't fix is
  the new `ApiFailed`, where 0.2.3 gave `Failed(claudeCodeError)` with only
  Claude Code's text. It carries Claude Code's `category` (its `error`, an
  `ApiErrorCategory`), the specific `cause` (its `api_error`, an
  `ApiErrorCause` of the 41 its 2.1.332 schema lists, or null), the HTTP
  `status`, the text as `why`, and `asked`. Its `kind`, an
  `ApiFailureKind`, says whether the same conversation may work later
  (`temporary`), needs a change outside it (`setup`), or needs a change to
  it (`conversation`). Experiment 44 recorded the lines; the tests replay
  each one.
- `RunResult` has a new subtype, so a `switch` over every result needs a
  case for it.
- Claude Code's message for an API failure is no longer read as the model
  speaking. Claude Code documents some failures as raised before any
  request is sent, so one printed while messages are appended fails the
  run with `asked` false, and doesn't raise the `askedBeforeEveryMessage`
  alarm.
- `FailureReason.claudeCodeError` remains for an error result with no such
  message.

## 0.2.3

- `ClaudeCodeSetup.effort` starts `claude` with `--effort`: a
  `ClaudeCodeEffort` of the flag's five levels (`low`, `medium`, `high`,
  `xhigh`, `max`), or null, the default, for the model's own. It is part of
  the setup's equality, so a `claude` started at one effort is never taken
  for a setup with another. Experiment 43 found that Claude Code sends it
  only to models that take it, lowers a level a model lacks without a
  warning, and on 2.1.112 ignores it for the 5.5 models. A level the flag
  doesn't list, such as `ultra`, makes 2.1.112 refuse to start, so the type
  can't hold one.

## 0.2.2

- Follows Claude Code when the API overloads mid-reply (experiment 42). A
  message that ends with no `message_delta` was abandoned. If Claude Code
  then asks the model again from the start, the run follows it, and the new
  `onTextRetracted` callback says the text given to `onText` so far is not
  part of the answer. A retry without streaming that answers in text is
  answered from Claude Code's result. When it asks the model to continue
  the blocks it kept, or retries without streaming and the reply calls
  tools, the run stops with the new
  `FailureReason.replyRepairedAfterOverload`, where 0.2.1 failed with
  `toolsWithoutToolUse` or waited until its deadline.
- `FailureReason` has a new value, so a `switch` over every value needs a
  case for it.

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
