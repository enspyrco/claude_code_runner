import 'dart:io';

import 'claude_code_process.dart';
import 'claude_message.dart';
import 'run_result.dart';

/// Runs one conversation in a `claude` of its own and ends it: starts one
/// for [setup] with [launcher], writes [planted] one at a time, each only
/// appended, then [question], and returns once the whole answer ends, or
/// [deadline] passes. Every line `claude` writes to stdout is copied to
/// [rawOutput] when given. [onText] is given the reply's text as it
/// streams, [onTextRetracted] is called when the text given so far is not
/// part of the answer, and [log] is given what is for whoever runs this.
///
/// A `claude` that does not start is [Failed] with
/// [FailureReason.notStarted], the model never asked. A copy to
/// [rawOutput] that fails is said in the log when it fails; the run goes
/// on.
Future<RunEnded> runConversation(
  ClaudeCodeSetup setup,
  ClaudeCodeLauncher launcher, {
  required List<ClaudeMessage> planted,
  required UserMessage question,
  required Duration deadline,
  File? rawOutput,
  void Function(String text)? onText,
  void Function()? onTextRetracted,
  void Function(String line)? log,
}) async {
  final say = log ?? launcher.log;
  // Opened here, not by openWrite alone: openWrite opens lazily, and an
  // open that fails before the first write is an error no one can catch.
  IOSink? sink;
  if (rawOutput != null) {
    try {
      await rawOutput.writeAsString('');
      sink = rawOutput.openWrite();
    } on FileSystemException catch (e) {
      say('raw output to ${rawOutput.path} failed: ${e.message}');
    }
  }
  final copied = sink?.done.then<void>(
    (_) {},
    onError: (Object e) => say('raw output to ${rawOutput?.path} failed: $e'),
  );
  try {
    final started = await WaitingClaude.start(setup, launcher, rawOutput: sink);
    return switch (started) {
      Started(:final claude) => await claude.run(
        planted,
        question,
        deadline: deadline,
        onText: onText,
        onTextRetracted: onTextRetracted,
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
    // close() returns the same failure [copied] has already said.
    await sink?.close().then<void>((_) {}, onError: (Object _) {});
    await copied;
  }
}
