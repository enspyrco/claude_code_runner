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
