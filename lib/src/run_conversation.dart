import 'dart:io';

import 'claude_code_process.dart';
import 'claude_message.dart';
import 'run_result.dart';

/// Runs one conversation in a `claude` of its own and ends it: starts one
/// for [setup] with [launcher], writes [planted] one at a time, each only
/// appended, then [question], and returns once the whole answer ends, or
/// [deadline] passes. Every line `claude` writes to stdout is copied to
/// [rawOutput] when given. [onText] is given the reply's text as it
/// streams, and [log] what is for whoever runs this.
///
/// A `claude` that does not start is [Failed] with
/// [FailureReason.notStarted], the model never asked.
Future<RunEnded> runConversation(
  ClaudeCodeSetup setup,
  ClaudeCodeLauncher launcher, {
  required List<ClaudeMessage> planted,
  required UserMessage question,
  required Duration deadline,
  File? rawOutput,
  void Function(String text)? onText,
  void Function(String line)? log,
}) async {
  final sink = rawOutput?.openWrite();
  try {
    final started = await WaitingClaude.start(
      setup,
      launcher,
      rawOutput: sink,
    );
    return switch (started) {
      Started(:final claude) => await claude.run(
        planted,
        question,
        deadline: deadline,
        onText: onText,
        log: log,
      ),
      NotStarted(:final why) => (
        result: Failed(
          reason: FailureReason.notStarted,
          why: why,
          asked: false,
        ),
        initTools: null,
        folderLeft: null,
      ),
      NotStartedFolderLeft(:final why, :final folder) => (
        result: Failed(
          reason: FailureReason.notStarted,
          why: why,
          asked: false,
        ),
        initTools: null,
        folderLeft: folder,
      ),
    };
  } finally {
    await sink?.close();
  }
}
