# claude_code_runner

Runs Claude Code (`claude -p`) as a model you call, not as an agent. Every
one of Claude Code's own tools is switched off. The conversation you give
it reaches the model exactly as given, one message at a time. Tools you
offer are proposed by the model but never run. And you get back a typed
result: the answer, what it cost in tokens, and the seat's rate limits.

It signs in with a Claude Code seat's setup token (`claude setup-token`),
so a run is billed to the seat, not to an API key.

```dart
import 'dart:io';

import 'package:claude_code_runner/claude_code_runner.dart';

Future<void> main() async {
  final version = await ClaudeCodeVersion.of('claude');
  final flags = version == null ? null : ClaudeCodeFlags.forVersion(version);
  if (flags == null) throw StateError('no Claude Code this runner knows');

  final ended = await runConversation(
    ClaudeCodeSetup(
      signIn: ClaudeCodeSetupToken.parse(Platform.environment['TOKEN']!)!,
      model: ClaudeModel.parse('claude-haiku-4-5')!,
      systemPrompt: '',
    ),
    ClaudeCodeLauncher(
      flags: flags,
      workingFolder: Directory('/tmp/empty-folder'),
    ),
    planted: [
      UserMessage.text('My name is Ada.'),
      AssistantMessage.text('Hello Ada.'),
    ],
    question: UserMessage.text('What is my name?'),
    deadline: const Duration(minutes: 5),
    rawOutput: File('run.jsonl'),
  );
  switch (ended.result) {
    case Answered(:final text, :final usage, :final rateLimits):
      print(
        '$text (${usage?.prompt} tokens in, '
        '${rateLimits?.sevenDay?.utilisation} of the week used)',
      );
    case ToolsProposed(:final calls):
      print('wants to call ${calls.map((c) => c.name)}');
    case Refused(:final rateLimits):
      print('seat over its limit until ${rateLimits.resetsAt}');
    case ApiFailed(:final kind, :final why):
      print('the API failed (${kind.name}): $why');
    case Failed(:final why):
      print('failed: $why');
    case DeadlineHit(:final deadline):
      print('still going after $deadline');
  }
}
```

The same program is `example/claude_code_runner_example.dart`, which the
analyzer checks.

## How a conversation goes in

Claude Code reads stream-json on stdin. The runner writes each planted
message as its own line, with `shouldQuery: false`, so Claude Code appends
it without asking the model anything. It waits for Claude Code to
acknowledge each user message before writing the next. Only the last
message, the question, asks the model.

So the model reads real turns, in order, exactly as you wrote them. Text
inside a message can never pass for another turn, and tool calls and
results are real `tool_use` and `tool_result` blocks. If Claude Code ever
asks the model before the question (if `shouldQuery` stopped holding), the
run fails, and the failure is marked as an alarm.

## What it takes away

Claude Code is an agent with tools. The runner starts it with flags and an
environment that take everything away:

- `--tools ""` (no built-in tools), and on 2.1.311 and later `--restricted`
  and `--safe-mode`;
- `--setting-sources ""`, `--strict-mcp-config` and
  `--disable-slash-commands`: nothing from the user's settings, MCP
  servers, hooks or skills loads;
- a fresh `HOME` and `CLAUDE_CONFIG_DIR` per process, deleted after;
- `DISABLE_AUTO_COMPACT`, so a full context fails, never becomes a silent
  summary; `ENABLE_TOOL_SEARCH=false`; and
  `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`.

Then it checks that this held, on every run. Claude Code's init must list
exactly the tools offered. Its MCP status must show only the runner's own
server. A compaction fails the run. Tools you offer are served from an MCP
server the runner answers itself, over Claude Code's own stdin and stdout.
When the model calls one, Claude Code asks permission, and the runner never
answers. The model's message ends, the runner returns the calls as
`ToolsProposed` and ends the process. Nothing ran.

`ClaudeCodeFlags` names the versions these walls were checked against:
2.1.311 and later, and 2.1.112 (the last plain-JavaScript release, which
lacks `--restricted` and `--safe-mode`).

## What Claude Code adds regardless

The runner adds no text of its own to anything the model reads. Claude
Code adds some whatever you do, measured on 2.1.332:

- to the system prompt, a billing-header line and "You are a Claude agent,
  built on Anthropic's Claude Agent SDK.";
- to the first user message, an environment note: the working folder, the
  operating system and the shell;
- to the last user message, "Today's date is …" and a line saying how many
  tokens are left. `ClaudeCodeLauncher(tokensLeftLine: false)` switches the
  tokens-left line off. `CLAUDE_CODE_OVERRIDE_DATE` does not change the
  date on 2.1.332.

With the runner's flags, a one-line prompt costs 341 prompt tokens on
Haiku 4.5, and 379 to 383 on Opus 5.5, Sonnet 5.5 and Fable 5.2. The
context windows reported were 200k for Haiku 4.5 and 1M for the other
three. On a seat, the prompt cache is written for an hour.

## The working folder

Claude Code writes the working folder's path into the first message, so
**its name is text the model reads**. Name it for what it means to the
model. Use one folder for every run: identical request beginnings are what
the prompt cache matches, and a folder per run was measured to write about
36k tokens to the cache and read none
([experiment 28](https://github.com/enspyrco/claude_code_runner/tree/main/experiments/shared_working_directory_cache)).
With every tool off, nothing is ever written there.

## Keeping a claude running

Claude Code takes a few seconds to start. `WaitingClaude.start` starts one
ahead of time, a spare, which already answers its MCP server while it
waits. `run` it when the conversation arrives.

`run(keepAfterAnswer: true)` leaves the process running after a whole
answer, as `Answered.kept`. That `AnsweredClaude` takes the person's next
words, and only those, as text. One is never kept after a proposal, a
cut-off answer or a failure, because then its history is not what you
would resend. Each handle can be taken once: run it or `end()` it.

Two things to know before keeping any:

- **A continued conversation is not byte-identical to a fresh one.**
  Claude Code's own history holds each reply as the model gave it,
  thinking included. A fresh start is given only the text. Don't keep
  claudes when you are measuring the model.
- **A kept claude holds the seat's token in memory**, in its environment,
  for as long as it runs. Claude Code has no timeout of its own: one left
  waiting on a permission request was seen still waiting 53 hours later
  ([experiment 40](https://github.com/enspyrco/claude_code_runner/tree/main/experiments/rate_limit_event_on_tool_steps_and_refusals)).
  End every one you don't run. The deadline you give `run` is the only
  thing that ends a run Claude Code never finishes.

## Rate limits

Claude Code reports a seat's rate limits in a `rate_limit_event`: whether
the seat may be used, its five-hour and seven-day windows' utilisation, and
when each resets. On a plain answer it comes before the result. On a tool
step it comes on the line after the model's message ends, so the runner
waits up to `rateLimitWait` (2 s) for it, and ends as soon as it arrives.
A seat over its limit is `Refused`, with the window and its reset time.
The order on a plain answer was measured in
[experiment 39](https://github.com/enspyrco/claude_code_runner/tree/main/experiments/claude_code_additions_on_a_seat),
and the order on a tool step and a refusal's events in
[experiment 40](https://github.com/enspyrco/claude_code_runner/tree/main/experiments/rate_limit_event_on_tool_steps_and_refusals).

## When the API fails

Claude Code retries a failing API call itself: an overload with its default
retries takes about three minutes and 11 requests to give up. When it does,
it prints a message of its own and an error, and the run is `ApiFailed`:

- `category`: Claude Code's broad category, such as `rateLimit` or
  `billingError`. It doesn't follow the HTTP error: a 529 overload comes as
  `serverError`, a 403 as `authenticationFailed`.
- `cause`: the specific cause, one of 41 that Claude Code's SDK schema lists,
  such as `maxOutputTokens` or `connectionFailed`. Null for a plain HTTP
  error, and for a cause this version of the runner doesn't know.
- `status`: the HTTP status, when there was one.
- `kind`: what sending the same conversation again can expect. `temporary`
  may work later; `setup` won't until something outside the conversation
  changes, such as the sign-in, billing or model; `conversation` won't
  until the conversation changes. How long to wait, and whether to try
  again, is yours to decide.

A deadline shorter than Claude Code's retries ends the run as `DeadlineHit`
first. Every case was recorded in
[experiment 44](https://github.com/enspyrco/claude_code_runner/tree/main/experiments/claude_code_api_error_lines),
and the tests replay each recording through the runner.
