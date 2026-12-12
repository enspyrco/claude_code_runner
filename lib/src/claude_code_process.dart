import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:checked_json/checked_json.dart';

import 'claude_code_sign_in.dart';
import 'claude_code_version.dart';
import 'claude_event.dart';
import 'claude_message.dart';
import 'claude_model.dart';
import 'run_result.dart';

/// Starts a process; [Process.start] unless a test passes another.
typedef ProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
});

/// What fixes a `claude` when it starts: how it signs in, its model, its
/// system prompt (empty allowed) and the tools it offers, none by default.
/// Two are equal when all four are, so a `claude` started for one can run
/// any conversation for the other.
final class ClaudeCodeSetup {
  ClaudeCodeSetup({
    required this.signIn,
    required this.model,
    required this.systemPrompt,
    List<OfferedTool> tools = const [],
    this.effort,
  }) : tools = List.unmodifiable(tools);

  final ClaudeCodeSignIn signIn;
  final ClaudeModel model;
  final String systemPrompt;
  final List<OfferedTool> tools;

  /// The effort `claude` starts with, for every reply it gives; null for
  /// the model's own default, which Claude Code chooses.
  final ClaudeCodeEffort? effort;

  @override
  bool operator ==(Object other) =>
      other is ClaudeCodeSetup &&
      other.signIn == signIn &&
      other.model == model &&
      other.effort == effort &&
      other.systemPrompt == systemPrompt &&
      other.tools.length == tools.length &&
      [for (var i = 0; i < tools.length; i++) other.tools[i] == tools[i]]
          .every((same) => same);

  @override
  int get hashCode =>
      Object.hash(signIn, model, effort, systemPrompt, Object.hashAll(tools));
}

/// How `claude` processes are started: the [executable], by path or by
/// name on [path], the [flags] it accepts, and the [workingFolder] every
/// one runs in.
///
/// Claude Code writes the working folder's path into the first message the
/// model reads, so its name is text the model reads, and one folder for
/// every `claude` keeps the requests' starts alike, which is what the
/// prompt cache matches on. With every tool off, nothing is written there.
final class ClaudeCodeLauncher {
  ClaudeCodeLauncher({
    required this.flags,
    required this.workingFolder,
    this.executable = 'claude',
    String? path,
    this.start = Process.start,
    this.createProcessFolder = newFolderInSystemTemp,
    this.clock = DateTime.now,
    this.tokensLeftLine = true,
    this.rateLimitWait = const Duration(seconds: 2),
    void Function(String line)? log,
  }) : path = path ?? Platform.environment['PATH'] ?? '/usr/bin:/bin',
       log = log ?? _silent;

  final ClaudeCodeFlags flags;
  final Directory workingFolder;
  final String executable;

  /// Whether Claude Code ends the message the model answers with its line
  /// saying how many tokens are left. On by default, as Claude Code has it.
  final bool tokensLeftLine;

  /// How long a run that ends in tool calls waits after the model's message
  /// for the seat's rate limits, which Claude Code sends on the line after.
  /// Not waited for under [ClaudeCodeFlags.withoutSafeModeOrRestricted],
  /// which no one has seen send them.
  final Duration rateLimitWait;

  /// The only variable of this process's environment `claude` is given.
  final String path;

  final ProcessStarter start;

  /// Makes the folder a `claude` keeps its home, config and system prompt
  /// in.
  final Future<Directory> Function() createProcessFolder;

  final DateTime Function() clock;

  /// Where what is for whoever runs this goes: a failed run's stderr,
  /// unreadable lines, alarms. Never the token.
  final void Function(String line) log;

  /// A new folder in the system temp folder.
  static Future<Directory> newFolderInSystemTemp() =>
      Directory.systemTemp.createTemp('claude-code-process');

  static void _silent(String _) {}

  /// Every flag but the MCP server's is there to take something away.
  /// `--tools ""` offers the model no built-in tool; `--restricted` removes
  /// the tools that run code or reach the web even if a later Claude Code
  /// reads `--tools ""` differently; `--safe-mode` stops hooks, skills,
  /// plugins and MCP servers the user's settings would load, which
  /// `--setting-sources ""` alone does not, and leaves the SDK server here,
  /// which the runner itself answers. `--permission-prompt-tool stdio` has
  /// Claude Code ask the runner before any offered tool runs, which the
  /// runner never answers. [flags] leaves out the two a Claude Code does
  /// not accept. Never `--bare`: it reads only `ANTHROPIC_API_KEY`, never
  /// the seat.
  ///
  /// The messages go in as stream-json: a text prompt is abandoned when
  /// stdin stays empty for 3 s, which a waiting claude's does.
  static List<String> arguments(
    ClaudeModel model,
    ClaudeCodeFlags flags, {
    required File systemPromptFile,
    ClaudeCodeEffort? effort,
  }) => [
    '-p',
    '--tools',
    '',
    if (flags == ClaudeCodeFlags.everyFlag) ...['--restricted', '--safe-mode'],
    '--strict-mcp-config',
    '--mcp-config',
    jsonEncode({
      'mcpServers': {
        toolServer: {'type': 'sdk', 'name': toolServer},
      },
    }),
    '--permission-prompt-tool',
    'stdio',
    '--setting-sources',
    '',
    '--disable-slash-commands',
    '--no-session-persistence',
    '--input-format',
    'stream-json',
    '--output-format',
    'stream-json',
    '--verbose',
    '--include-partial-messages',
    '--model',
    model.value,
    if (effort != null) ...['--effort', effort.name],
    '--system-prompt-file',
    systemPromptFile.path,
  ];
}

/// How starting a `claude` went.
sealed class StartResult {
  const StartResult();
}

/// It started, and waits for its conversation.
final class Started extends StartResult {
  const Started(this.claude);
  final WaitingClaude claude;
}

/// It did not start, because [why], and nothing of it is left.
final class NotStarted extends StartResult {
  const NotStarted(this.why);
  final String why;
}

/// It did not start, because [why], and the [folder] made for it could not
/// be deleted, so something of it is still on disk.
final class NotStartedFolderLeft extends StartResult {
  const NotStartedFolderLeft(this.why, this.folder);
  final String why;
  final Directory folder;
}

/// A held claude was run, or ended, after it had already been: a bug in
/// whoever holds it.
final class ClaudeTakenTwice extends Error {
  @override
  String toString() => 'a held claude was taken twice';
}

/// A running `claude` its caller holds between runs. Each is taken once:
/// run or ended, after which the handle is spent.
///
/// A held claude is a live process with its sign-in's token in its
/// environment, so whoever keeps one keeps the token in memory, and must
/// end every one it does not run.
sealed class HeldClaude {
  HeldClaude._(this._claude);

  final _Claude _claude;
  var _taken = false;

  ClaudeCodeSetup get setup => _claude.setup;

  /// When its process started.
  DateTime get started => _claude.started;

  bool get hasExited => _claude.hasExited;

  void _take() {
    if (_taken) throw ClaudeTakenTwice();
    _taken = true;
  }

  /// Ends it at once: kills it and deletes its folder, logging to the
  /// launcher's log when the folder can't be deleted. For a claude no run
  /// waits on.
  Future<void> end() {
    _take();
    return _claude.end(_claude.launcher.log);
  }

  Future<RunEnded> _run(
    List<ClaudeMessage> messages, {
    required Duration deadline,
    required bool keepAfterAnswer,
    required void Function(String text)? onText,
    required void Function()? onTextRetracted,
    required Future<void>? stop,
    required void Function(String line)? log,
  }) async {
    _take();
    final claude = _claude;
    final say = log ?? claude.launcher.log;
    if (claude.hasExited || claude.askedToRunTool) {
      return (
        result: claude.askedToRunTool
            ? const Failed(
                reason: FailureReason.askedToRunTool,
                why: 'a held claude asked to run a tool before it was run',
                asked: false,
              )
            : const Failed(
                reason: FailureReason.heldClaudeExited,
                why: 'a held claude had exited before it was run',
                asked: false,
              ),
        initTools: claude.initTools,
        folderLeft: await _finish(claude, say),
      );
    }
    claude.log = say;
    final RunResult result;
    var returned = false;
    try {
      result = await _Conversation(
        claude,
        messages,
        {for (final tool in claude.setup.tools) tool.name.offered},
        onText: onText ?? (_) {},
        onTextRetracted: onTextRetracted ?? () {},
        model: claude.setup.model,
        log: say,
        rateLimitWait: switch (claude.launcher.flags) {
          ClaudeCodeFlags.everyFlag => claude.launcher.rateLimitWait,
          ClaudeCodeFlags.withoutSafeModeOrRestricted => null,
        },
      ).run(deadline, stop: stop ?? Completer<void>().future);
      returned = true;
    } finally {
      // Whatever escapes a run, the claude it took, and its token, ends.
      if (!returned) await claude.end(say);
    }
    claude.log = claude.launcher.log;
    // Kept only after a whole answer: what its history then holds is what
    // the caller would resend.
    if (result case Answered(stop: AnswerStop.finished, :final text)
        when keepAfterAnswer && !claude.hasExited) {
      final kept = AnsweredClaude._(claude, [
        ...switch (this) {
          AnsweredClaude(:final held) => held,
          WaitingClaude() => const <ClaudeMessage>[],
        },
        ...messages,
        AssistantMessage.text(text),
      ]);
      return (
        result: Answered(
          text: result.text,
          usage: result.usage,
          stop: result.stop,
          rateLimits: result.rateLimits,
          kept: kept,
        ),
        initTools: claude.initTools,
        folderLeft: null,
      );
    }
    final int exitCode;
    final Directory? folderLeft;
    try {
      exitCode = await claude.finish();
      folderLeft = null;
    } on FileSystemException catch (e) {
      say(
        'claude\'s folder ${claude.scratch.path} could not be deleted: '
        '${e.message}',
      );
      return (
        result: result,
        initTools: claude.initTools,
        folderLeft: claude.scratch,
      );
    }
    // A proposal of tools ends with `claude` killed, as it must be.
    // So does a refusal: the seat said no, and claude was ended.
    final endedOnPurpose = result is ToolsProposed || result is Refused;
    if (!(result is Answered || endedOnPurpose) ||
        (exitCode != 0 && !endedOnPurpose)) {
      say('claude code exited $exitCode: ${_clip(claude.stderr)}');
    }
    return (
      result: result,
      initTools: claude.initTools,
      folderLeft: folderLeft,
    );
  }

  /// Ends [claude] and returns its folder when it could not be deleted.
  static Future<Directory?> _finish(
    _Claude claude,
    void Function(String line) log,
  ) async {
    try {
      await claude.finish();
      return null;
    } on FileSystemException catch (e) {
      log(
        'claude\'s folder ${claude.scratch.path} could not be deleted: '
        '${e.message}',
      );
      return claude.scratch;
    }
  }
}

/// A `claude` started and given nothing yet. It answers its MCP server
/// from the moment it starts, so it is ready before a run takes it.
final class WaitingClaude extends HeldClaude {
  WaitingClaude._(super.claude) : super._();

  /// Starts `claude` for [setup] with [launcher], waiting for messages on
  /// stdin. Each line it writes to stdout is copied to [rawOutput] as it
  /// comes, which the caller closes once the claude is done with.
  ///
  /// A fresh home and config per `claude`, so no login, transcript or
  /// setting outlives it or is shared between concurrent runs.
  static Future<StartResult> start(
    ClaudeCodeSetup setup,
    ClaudeCodeLauncher launcher, {
    IOSink? rawOutput,
  }) async {
    final Directory scratch;
    try {
      scratch = await launcher.createProcessFolder();
    } on FileSystemException catch (e) {
      return NotStarted('claude code could not be set up: ${e.message}');
    }
    var startedClaude = false;
    var cleanedUp = false;
    Process? process;
    try {
      final home = await Directory('${scratch.path}/home').create();
      final config = await Directory('${scratch.path}/config').create();
      // A file, not an argument: an argument is readable by every user on
      // the box in `ps`, and Linux caps one at 128 KiB.
      final systemPromptFile = File('${scratch.path}/system-prompt');
      await systemPromptFile.writeAsString(setup.systemPrompt, flush: true);
      final started = process = await launcher.start(
        launcher.executable,
        ClaudeCodeLauncher.arguments(
          setup.model,
          launcher.flags,
          systemPromptFile: systemPromptFile,
          effort: setup.effort,
        ),
        workingDirectory: launcher.workingFolder.path,
        environment: {
          'PATH': launcher.path,
          'HOME': home.path,
          'CLAUDE_CONFIG_DIR': config.path,
          // Takes away what a run does not ask for, such as 2.1.112's
          // request for a session title, which carries the prompt to
          // another model.
          'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC': '1',
          // A full context is refused rather than summarised: a summary
          // would stand in for the given messages without saying so.
          'DISABLE_AUTO_COMPACT': '1',
          // Without it, a Claude Code that offers any tool also sends the
          // model a placeholder tool its init does not list.
          'ENABLE_TOOL_SEARCH': 'false',
          if (!launcher.tokensLeftLine)
            'CLAUDE_CODE_TOTAL_TOKENS_REMINDER': 'off',
          ...switch (setup.signIn) {
            ClaudeCodeSetupToken(:final token) => {
              'CLAUDE_CODE_OAUTH_TOKEN': token,
            },
          },
        },
        includeParentEnvironment: false,
      );
      final claude = _Claude(
        started,
        scratch,
        setup,
        launcher,
        rawOutput: rawOutput,
      );
      startedClaude = true;
      return Started(WaitingClaude._(claude));
    } on Exception catch (e) {
      final why = switch (e) {
        ProcessException(:final message) =>
          'claude code did not start: $message',
        FileSystemException(:final message) =>
          'claude code could not be set up: $message',
        _ => 'claude code did not start: $e',
      };
      cleanedUp = true;
      try {
        await scratch.delete(recursive: true);
      } on FileSystemException catch (d) {
        return NotStartedFolderLeft(
          '$why, and its folder ${scratch.path} could not be deleted: '
          '${d.message}',
          scratch,
        );
      }
      return NotStarted(why);
    } finally {
      // A process that is not handed back, with its token, is ended.
      if (!startedClaude) process?.kill(ProcessSignal.sigkill);
      // An Error from a starter is a bug that goes on up, but its folder,
      // with the system prompt in it, does not stay behind.
      if (!cleanedUp && !startedClaude) {
        try {
          await scratch.delete(recursive: true);
        } on FileSystemException catch (d) {
          launcher.log('folder ${scratch.path} left: ${d.message}');
        }
      }
    }
  }

  /// Runs the conversation: [planted] written first, one at a time, each
  /// only appended, so the model reads them exactly as given and in order;
  /// then [question], the message the model answers. Runs for at most
  /// [deadline], and ends early when [stop] completes. [onText] is given
  /// the reply's text as it streams. [onTextRetracted] is called when the
  /// text given so far is not part of the answer: the API overloaded and
  /// Claude Code asked the model again. The answer itself is always
  /// whole. [log] is given what is for whoever runs this, the launcher's
  /// log by default.
  ///
  /// With [keepAfterAnswer], a whole answer leaves the claude running, as
  /// [Answered.kept]; otherwise, and after any other ending, it is ended.
  Future<RunEnded> run(
    List<ClaudeMessage> planted,
    UserMessage question, {
    required Duration deadline,
    bool keepAfterAnswer = false,
    void Function(String text)? onText,
    void Function()? onTextRetracted,
    Future<void>? stop,
    void Function(String line)? log,
  }) => _run(
    [...planted, question],
    deadline: deadline,
    keepAfterAnswer: keepAfterAnswer,
    onText: onText,
    onTextRetracted: onTextRetracted,
    stop: stop,
    log: log,
  );
}

/// A `claude` that gave a whole answer and was kept: its next run
/// continues the conversation it [held].
///
/// Not the same as starting afresh with [held]: Claude Code's own history
/// holds each reply as the model gave it, thinking included, where a fresh
/// start is given only the text.
final class AnsweredClaude extends HeldClaude {
  AnsweredClaude._(super.claude, List<ClaudeMessage> held)
    : held = List.unmodifiable(held),
      super._();

  /// Every message written to it, and each reply as an assistant message
  /// of its text, in order.
  final List<ClaudeMessage> held;

  /// Continues the conversation with what the person [said], one message
  /// of a text block each, which the model answers. As [WaitingClaude.run]
  /// otherwise.
  Future<RunEnded> run(
    List<TextBlock> said, {
    required Duration deadline,
    bool keepAfterAnswer = false,
    void Function(String text)? onText,
    void Function()? onTextRetracted,
    Future<void>? stop,
    void Function(String line)? log,
  }) => _run(
    [UserMessage(said)],
    deadline: deadline,
    keepAfterAnswer: keepAfterAnswer,
    onText: onText,
    onTextRetracted: onTextRetracted,
    stop: stop,
    log: log,
  );
}

String _clip(String s) => s.length <= 2000 ? s : '${s.substring(0, 2000)}…';

/// One run's exchange with a `claude`: checks which tools it offers,
/// writes the messages one at a time, and reads its events until the run
/// is settled.
///
/// Whether anything left the machine decides how a failed run reads:
/// until the last message is written, Claude Code has asked the model
/// nothing, so a failure then has `asked` false; after it, the request may
/// already have gone.
final class _Conversation {
  _Conversation(
    this.claude,
    this.messages,
    this.offered, {
    required this.onText,
    required this.onTextRetracted,
    required this.model,
    required this.log,
    required this.rateLimitWait,
  });

  final _Claude claude;
  final List<ClaudeMessage> messages;

  /// The names the tools are offered under, as the model sees them.
  final Set<String> offered;
  final void Function(String text) onText;
  final void Function() onTextRetracted;
  final ClaudeModel model;
  final void Function(String line) log;

  /// How long a proposal waits for the rate limits after its message; null
  /// to end it at once.
  final Duration? rateLimitWait;

  /// The seat's rate limits, once Claude Code has said them.
  RateLimits? _rateLimits;

  /// The limits Claude Code's own message said the seat was refused under.
  RateLimits? _limitReached;

  /// Claude Code's own message for an API failure, since the model's last
  /// message began.
  ApiErrorReported? _apiError;

  /// A proposal made, waiting for the rate limits before the run ends.
  ToolsProposed? _proposal;
  Timer? _waiting;

  final _settled = Completer<RunResult>();

  /// The index of the next message to write, whether the last one has been
  /// written, and whether an appended one waits for Claude Code to say so.
  var _next = 0;
  var _asked = false;
  var _waitingForAck = false;

  /// The model's message so far: its text, the calls it is making, keyed by
  /// their block's index, and what it reported spending.
  final _text = StringBuffer();
  final _calls = <int, _CallArriving>{};
  Object? _startUsage;
  int? _output;
  int? _thinking;
  ({StopReason reason, String wire})? _stopReason;

  /// Whether the model's message so far has said why it stopped, which a
  /// message the API finished always does before `message_stop`, and
  /// whether Claude Code has reported a finished block of it.
  var _stopSaid = false;
  var _blockFinished = false;

  /// Whether an overloaded message was abandoned and Claude Code is asking
  /// the model again, with no new message started yet.
  var _retrying = false;

  /// Runs for at most [deadline], stopping if [stop] completes, with a
  /// value or an error, first.
  Future<RunResult> run(Duration deadline, {required Future<void> stop}) async {
    void stopped([Object? _]) {
      if (!_settled.isCompleted) {
        _stop(FailureReason.stopped, 'the caller stopped the run');
      }
    }

    // A subscription, so the caller's future, which may outlive the run,
    // lets go of it once the run ends.
    final stopping = stop.asStream().listen(stopped, onError: stopped);
    try {
      return await _run().timeout(deadline);
    } on TimeoutException {
      // Settled here, so a check still running writes nothing after. A
      // proposal waiting only for the rate limits is a whole answer, ended
      // the one way every proposal ends.
      if (_proposal != null) {
        _endProposal();
      } else {
        claude.kill();
        _settle(DeadlineHit(deadline: deadline, asked: _asked));
      }
      return _settled.future;
    } finally {
      _waiting?.cancel();
      claude.unlisten();
      await stopping.cancel();
    }
  }

  Future<RunResult> _run() async {
    final refused = await _checkMcp();
    // A run stopped during the check is settled already, and nothing more
    // is written to it.
    if (_settled.isCompleted) return _settled.future;
    if (refused != null) return refused;
    claude.listen(
      _read,
      ended: () => _proposal == null
          ? _settle(
              _failed(FailureReason.claudeCodeExited, 'claude code exited'),
            )
          : _endProposal(),
      // Settled here, at the request, so no line still in the pipe can
      // settle the run as a success first.
      askedToRun: () => _settle(
        _failed(
          FailureReason.askedToRunTool,
          'claude code asked the runner to run a tool',
        ),
      ),
    );
    _writeNext();
    return _settled.future;
  }

  /// [why] as the failure it is, given whether the model was asked yet.
  RunResult _failed(FailureReason reason, String why) =>
      Failed(reason: reason, why: why, asked: _asked);

  void _settle(RunResult result) {
    if (!_settled.isCompleted) _settled.complete(result);
  }

  void _stop(FailureReason reason, String why) {
    claude.kill();
    _settle(_failed(reason, why));
  }

  /// Asks Claude Code, before any message, which MCP tools it offers:
  /// exactly the offered ones from the runner's one server, or no model
  /// turn runs. Null when they are.
  Future<RunResult?> _checkMcp() async {
    // Claude Code lists the runner's server only once it has connected to
    // it, which ends with its asking the server for its tools.
    if (!await claude.toolsListed) {
      return const Failed(
        reason: FailureReason.toolsNeverListed,
        why: 'claude code exited before it asked the runner for its tools',
        asked: false,
      );
    }
    // It registers the server only once the answer to that has reached it,
    // so the server may be missing or pending for a moment after.
    final settling = Stopwatch()..start();
    while (true) {
      final status = await claude.control({'subtype': 'mcp_status'});
      switch (status) {
        case null:
          return const Failed(
            reason: FailureReason.mcpStatusUnsaid,
            why: 'claude code did not say which MCP tools it offers',
            asked: false,
          );
        case {'mcpServers': []} ||
                {'mcpServers': [{'name': toolServer, 'status': 'pending'}]}
            when settling.elapsed < const Duration(seconds: 5):
          await Future<void>.delayed(const Duration(milliseconds: 20));
          continue;
        case {'mcpServers': []} ||
            {'mcpServers': [{'name': toolServer, 'status': 'pending'}]}:
          return const Failed(
            reason: FailureReason.mcpServerNotConnected,
            why: 'the runner\'s MCP server did not connect within 5 s',
            asked: false,
          );
        case {
          'mcpServers': [
            {
              'name': toolServer,
              'status': 'connected',
              'tools': final List<Object?> tools,
            },
          ],
        }:
          final names = {
            for (final tool in tools)
              if (tool case {'name': final String name}) '$offeredPrefix$name',
          };
          if (names.length == tools.length && _same(names, offered)) {
            return null;
          }
          return Failed(
            reason: FailureReason.otherMcpTools,
            why:
                'claude code offers MCP tools other than those asked for: '
                '${names.join(' ')}',
            asked: false,
          );
        default:
          return Failed(
            reason: FailureReason.otherMcpServers,
            why:
                'claude code offers MCP servers other than the runner\'s: '
                '${_clip(jsonEncode(status))}',
            asked: false,
          );
      }
    }
  }

  /// Writes messages until one must be acknowledged first, or the last is
  /// written.
  void _writeNext() {
    if (_settled.isCompleted) return;
    while (_next < messages.length) {
      final message = messages[_next];
      final last = _next == messages.length - 1;
      _next++;
      if (last) _asked = true;
      // A kept claude is continued with user messages only, so counting
      // from this run's first message gives every assistant one its own id.
      claude.write(stdinLine(message, index: _next - 1, last: last));
      if (last) return;
      if (message.role == MessageRole.user) {
        _waitingForAck = true;
        return;
      }
    }
  }

  void _read(String line) {
    if (_settled.isCompleted) return;
    // The walls that hold for the whole run come first, so no phase of it,
    // the wait after a proposal included, can pass one by.
    switch (ClaudeEvent.parse(line, model: model)) {
      case Initialised(:final tools) when !_same(tools.toSet(), offered):
        // The last wall: if the flags ever stop taking every built-in tool
        // away, or another tool slips in, no model turn runs.
        claude.initTools = tools;
        final why = 'claude code offered tools: ${tools.join(' ')}';
        if (_asked) {
          log('ALARM: $why, after the messages were written');
          _stop(FailureReason.otherToolsOfferedAfterAsking, why);
        } else {
          _stop(FailureReason.otherToolsOffered, why);
        }
      case Initialised(:final tools):
        claude.initTools = tools;
      case Unreadable():
        log('unreadable line: ${_clip(line)}');
      case Compacted():
        _stop(
          FailureReason.compacted,
          'claude code summarised the conversation in place of its messages',
        );
      case Unanswered(:final why):
        claude.kill();
        // A seat over its limit: Claude Code says so with a rejecting rate
        // limit and with a message of its own, without reaching the model.
        // Either is enough, in any order; the rate limit says each window's
        // use, so it is preferred.
        final refusedUnder = switch (_rateLimits) {
          final limits? when limits.status == RateLimitStatus.rejected =>
            limits,
          _ => _limitReached,
        };
        _settle(switch ((refusedUnder, _apiError)) {
          (final limits?, _) => Refused(
            rateLimits: limits,
            why: 'claude: $why',
          ),
          (_, final api?) => ApiFailed(
            category: api.category,
            cause: api.cause,
            status: api.status,
            why: 'claude: $why',
            asked: _asked,
          ),
          _ => _failed(FailureReason.claudeCodeError, 'claude: $why'),
        });
      case Notice():
        break;
      case RateLimited(:final rateLimits):
        _rateLimits = rateLimits;
        if (_proposal != null) _endProposal();
      case UsageLimitReached(:final rateLimits):
        _limitReached = rateLimits;
      // Some API failures are raised before any request is sent, so this
      // one is no sign the model was asked.
      case final ApiErrorReported api:
        _apiError = api;
      case final event when _proposal != null:
        _readAfterProposal(event);
      case _ when claude.initTools == null:
        _stop(
          FailureReason.initUnsaid,
          'claude code did not say which tools it offers',
        );
      case Acknowledged() when _waitingForAck:
        _waitingForAck = false;
        _writeNext();
      case Acknowledged():
        _stop(
          FailureReason.unexpectedAcknowledgement,
          'claude code acknowledged a message it was not waiting on',
        );
      case Other():
        break;
      case _ when !_asked:
        // Anything else before the last message means Claude Code asked the
        // model about a message that was only to be appended: a request
        // the caller did not make. The Agent SDK's types declare
        // `shouldQuery` but promise nothing about it, so every run checks it
        // held.
        _asked = true;
        const why =
            'claude code asked the model before every message was '
            'written';
        log('ALARM: $why');
        _stop(FailureReason.askedBeforeEveryMessage, why);
      // After an overload, Claude Code may ask again without streaming, and
      // then the reply comes only as these lines, which the runner does not
      // collect calls from.
      case AssistantSpoke(callsTools: true) when _retrying:
        _stop(
          FailureReason.replyRepairedAfterOverload,
          'the API overloaded mid-reply, and claude code asked again without '
          'streaming; the tool calls of that reply came only as whole '
          'messages',
        );
      case AssistantSpoke():
        _blockFinished = true;
      case MessageStarted(:final usage):
        if (_calls.isNotEmpty) {
          return _stop(
            FailureReason.askedAgainAfterTools,
            'the model called tools, and claude code asked the model again',
          );
        }
        _text.clear();
        _startUsage = usage;
        _output = null;
        _thinking = null;
        _stopReason = null;
        _stopSaid = false;
        _blockFinished = false;
        _retrying = false;
        _apiError = null;
      case TextArriving(:final text):
        _text.write(text);
        onText(text);
      case ToolCallStarted(:final index, :final id, :final name, :final input):
        if (!offered.contains(name)) {
          return _stop(
            FailureReason.toolNotOffered,
            'the model called $name, which was not offered; claude code '
            'answers that itself and may have asked the model again',
          );
        }
        if (_calls.containsKey(index)) {
          return _stop(
            FailureReason.repeatedToolCall,
            'a second tool call started in block $index',
          );
        }
        _calls[index] = _CallArriving(id, name, input);
      case ToolInputArriving(:final index, :final json):
        final arriving = _calls[index];
        if (arriving == null) {
          return _stop(
            FailureReason.inputForUnseenCall,
            'input arrived for a tool call the runner never saw start',
          );
        }
        arriving.json.write(json);
      case MessageDelta(:final stopReason, :final output, :final thinking):
        _stopReason = stopReason ?? _stopReason;
        _output = output ?? _output;
        _thinking = thinking ?? _thinking;
        _stopSaid = true;
      // A stop no `message_delta` came before is Claude Code's own, for a
      // message the API abandoned with an error such as an overload.
      case MessageStopped() when !_stopSaid && _blockFinished:
        // Claude Code keeps the finished blocks and asks the model to go
        // on from them, so the reply would be two messages, the second a
        // continuation of the first.
        _stop(
          FailureReason.replyRepairedAfterOverload,
          'the API overloaded mid-reply, and claude code asked the model to '
          'continue the part it kept',
        );
      case MessageStopped() when !_stopSaid:
        // Claude Code asks the model again from the start.
        _text.clear();
        _calls.clear();
        _retrying = true;
        onTextRetracted();
      case MessageStopped() when _calls.isNotEmpty:
        _propose();
      // Claude Code would ask the model to continue with a message of its
      // own, and its result would hold only the continuation.
      case MessageStopped()
          when _stopReason?.reason == StopReason.maxTokens ||
              _stopReason?.reason == StopReason.contextWindowExceeded:
        claude.kill();
        _settle(
          Answered(
            text: '$_text',
            usage: ClaudeEvent.streamUsage(_startUsage, _output, _thinking),
            stop: AnswerStop.cutOff,
            rateLimits: _rateLimits,
          ),
        );
      case MessageStopped():
        break;
      case Replied(:final text, :final usage, :final stop):
        _settle(
          Answered(
            text: text,
            usage: usage,
            stop: stop,
            rateLimits: _rateLimits,
          ),
        );
    }
  }

  /// After a proposal, Claude Code waits for a permission it is never
  /// given, so nothing more of the model's should come: a new message
  /// means it asked the model again, and a result means the turn went on
  /// without that permission. The rate limits, compaction and an error are
  /// read before this, as for the whole run.
  void _readAfterProposal(ClaudeEvent event) {
    switch (event) {
      case MessageStarted() ||
          TextArriving() ||
          ToolCallStarted() ||
          ToolInputArriving() ||
          Replied():
        _waiting?.cancel();
        _stop(
          FailureReason.askedAgainAfterTools,
          'the model called tools, and claude code went on without the '
          'runner\'s permission',
        );
      case Initialised() ||
          Acknowledged() ||
          MessageDelta() ||
          MessageStopped() ||
          Unanswered() ||
          Unreadable() ||
          Compacted() ||
          Notice() ||
          RateLimited() ||
          UsageLimitReached() ||
          ApiErrorReported() ||
          AssistantSpoke() ||
          Other():
        break;
    }
  }

  /// Ends the run with the waiting proposal and the rate limits said by
  /// now, stopping `claude`.
  void _endProposal() {
    _waiting?.cancel();
    claude.kill();
    if (_proposal case final proposal?) {
      _settle(
        ToolsProposed(
          text: proposal.text,
          calls: proposal.calls,
          usage: proposal.usage,
          rateLimits: _rateLimits,
        ),
      );
    }
  }

  /// Makes the proposal of the tools the model's message called, and ends
  /// the run with it once the rate limits come or [rateLimitWait] passes.
  /// `claude` waits meanwhile for a permission that never comes, so it
  /// asks nothing more; any failure stops it at once.
  void _propose() {
    if (_stopReason?.reason != StopReason.toolUse) {
      claude.kill();
      return _settle(
        _failed(
          FailureReason.toolsWithoutToolUse,
          'the model called tools but stopped for '
          '${_stopReason?.wire ?? 'no reason'}',
        ),
      );
    }
    final calls = <ToolCall>[];
    for (final index in _calls.keys.toList()..sort()) {
      final arriving = _calls[index]!;
      final id = ToolCallId.parse(arriving.id);
      if (id == null) {
        claude.kill();
        return _settle(
          _failed(
            FailureReason.unreadableCallId,
            'the model called ${arriving.name} with an unreadable id',
          ),
        );
      }
      final JsonObject input;
      try {
        input = arriving.input();
      } on FormatException catch (e) {
        claude.kill();
        return _settle(
          _failed(
            FailureReason.unreadableInput,
            'the model called ${arriving.name} with unreadable input: '
            '${e.message}',
          ),
        );
      }
      calls.add(
        ToolCall(
          id: id,
          // Offered, so it parses.
          name: ToolName.parseOffered(arriving.name)!,
          input: input,
        ),
      );
    }
    _proposal = ToolsProposed(
      text: '$_text',
      calls: calls,
      usage: ClaudeEvent.streamUsage(_startUsage, _output, _thinking),
    );
    switch (rateLimitWait) {
      case final wait?:
        _waiting = Timer(wait, _endProposal);
      case null:
        _endProposal();
    }
  }

  static bool _same(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}

/// A call the model's message is making: its id and name, the input its
/// block began with, and the JSON its input arrives as.
final class _CallArriving {
  _CallArriving(this.id, this.name, this.started);

  final String id;
  final String name;
  final Object? started;
  final json = StringBuffer();

  /// Its input, decoded once, here: as it arrived, or as its block began
  /// when nothing arrived. A [FormatException] says why when it is not one
  /// JSON object, names a key twice, or holds an integer past 2^53 - 1.
  JsonObject input() {
    final decoded = json.isEmpty
        ? started
        : decodeJsonRefusingDuplicateKeysAndUnsafeIntegers('$json');
    return JsonObject.parse(decoded) ??
        (throw const FormatException('not a JSON object'));
  }
}

/// A started `claude` and the folder it runs in.
///
/// It answers the runner's MCP server itself, from its start, so a
/// waiting claude is ready before any run takes it.
final class _Claude {
  _Claude(
    this.process,
    this.scratch,
    this.setup,
    this.launcher, {
    required this.rawOutput,
  }) : started = launcher.clock(),
       log = launcher.log {
    // Malformed bytes become U+FFFD, so the line reads as unreadable rather
    // than ending the stream with an error no one catches.
    _stdout = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          _route,
          onError: (Object e) => log('claude\'s stdout failed: $e'),
          onDone: _stdoutEnded,
        );
    _stderrListener = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          (text) {
            if (_stderr.length < 64 << 10) _stderr.write(text);
          },
          onError: (Object e) => log('claude\'s stderr failed: $e'),
          onDone: _stderrDone.complete,
        );
    // A write to a `claude` that has exited is its outcome to report, not a
    // failure of the runner's.
    unawaited(process.stdin.done.catchError((Object _) {}));
    unawaited(process.exitCode.then((_) => hasExited = true));
  }

  final Process process;
  final Directory scratch;
  final ClaudeCodeSetup setup;
  final ClaudeCodeLauncher launcher;

  /// Where each line of its stdout is copied, when anywhere.
  final IOSink? rawOutput;
  final DateTime started;
  var hasExited = false;

  /// Where its alarms go: the run's log while one runs.
  void Function(String line) log;

  /// The tools its init listed, once it has said: Claude Code sends init
  /// once, after the first user message, so a kept claude keeps it.
  List<String>? initTools;

  /// Whether Claude Code asked the runner to run a tool, for which it was
  /// ended.
  var askedToRunTool = false;

  late final StreamSubscription<String> _stdout;
  late final StreamSubscription<String> _stderrListener;

  void Function(String line)? _onLine;
  void Function()? _onEnded;
  final _unread = <String>[];
  final _stdoutDone = Completer<void>();
  final _stderrDone = Completer<void>();
  final _stderr = StringBuffer();

  /// Whether Claude Code asked the runner's server for its tools before its
  /// output ended.
  Future<bool> get toolsListed => _listed.future;
  final _listed = Completer<bool>();

  /// The runner's control requests waiting for Claude Code's response, by
  /// id.
  final _pending = <String, Completer<Object?>>{};
  var _requests = 0;

  /// What it has written to stderr, its first 64 KiB.
  String get stderr => _stderr.toString();

  /// Answers the control requests that are Claude Code's dealings with the
  /// runner's MCP server, and the responses to the runner's own; passes
  /// every other line on to the run, or keeps it for the next one.
  /// A permission request is never answered: that is what keeps an offered
  /// tool from running and the model from being asked again.
  void _route(String line) {
    rawOutput?.writeln(line);
    final Object? json;
    try {
      json = decodeJsonRefusingDuplicateKeysAndUnsafeIntegers(line);
    } on FormatException {
      (_onLine ?? _unread.add)(line);
      return;
    }
    switch (json) {
      case {
        'type': 'control_request',
        'request_id': final String id,
        'request': {'subtype': 'mcp_message', 'message': final Object? message},
      }:
        _answerMcp(id, message);
      case {'type': 'control_request', 'request': {'subtype': 'can_use_tool'}}:
        break;
      case {
        'type': 'control_response',
        'response': {'request_id': final String id} && final response,
      }:
        _pending.remove(id)?.complete(switch (response) {
          {'subtype': 'success', 'response': final Object? body} => body,
          _ => null,
        });
      default:
        (_onLine ?? _unread.add)(line);
    }
  }

  void _answerMcp(String requestId, Object? message) {
    if (message case {'method': 'tools/call'}) {
      // Claude Code asks this only once its permission is granted, which
      // the runner never grants. Any answer would be a tool result the
      // model could read and go on from, so there is none: claude is ended.
      final name = switch (message) {
        {'params': {'name': final Object? name}} => name,
        _ => '?',
      };
      log('ALARM: claude code asked the runner to run $name; it did not');
      askedToRunTool = true;
      kill();
      _onAskedToRun?.call();
      return;
    }
    final result = switch (message) {
      {'method': 'initialize', 'params': {'protocolVersion': final String v}} =>
        {
          'protocolVersion': v,
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': toolServer, 'version': '1'},
        },
      {'method': 'tools/list'} => () {
        if (!_listed.isCompleted) _listed.complete(true);
        return {
          'tools': [
            for (final tool in setup.tools) tool.toJson().asUncheckedMap(),
          ],
        };
      }(),
      _ => <String, Object?>{},
    };
    _send({
      'type': 'control_response',
      'response': {
        'subtype': 'success',
        'request_id': requestId,
        'response': {
          'mcp_response': {
            'jsonrpc': '2.0',
            'id': switch (message) {
              {'id': final Object id} => id,
              _ => 0,
            },
            'result': result,
          },
        },
      },
    });
  }

  /// Sends Claude Code the control request [request] and returns its
  /// response's body; null when it fails or `claude`'s output ends first.
  Future<Object?> control(Map<String, Object?> request) {
    if (_stdoutDone.isCompleted) return Future.value();
    final id = 'runner-${_requests++}';
    final response = _pending[id] = Completer<Object?>();
    _send({'type': 'control_request', 'request_id': id, 'request': request});
    return response.future;
  }

  void _send(Object message) => write('${jsonEncode(message)}\n');

  void _stdoutEnded() {
    _stdoutDone.complete();
    if (!_listed.isCompleted) _listed.complete(false);
    for (final waiting in _pending.values) {
      waiting.complete();
    }
    _pending.clear();
    _onEnded?.call();
  }

  /// Hands each line of its output to [onLine], those no run has read
  /// first, calls [ended] when its output ends, and [askedToRun] the moment
  /// Claude Code asks to run a tool, before any line still in the pipe:
  /// at once if it already has.
  void listen(
    void Function(String line) onLine, {
    required void Function() ended,
    required void Function() askedToRun,
  }) {
    if (askedToRunTool) return askedToRun();
    _onLine = onLine;
    _onEnded = ended;
    _onAskedToRun = askedToRun;
    final unread = [..._unread];
    _unread.clear();
    unread.forEach(onLine);
    if (_stdoutDone.isCompleted) ended();
  }

  void unlisten() {
    _onLine = null;
    _onEnded = null;
    _onAskedToRun = null;
  }

  void Function()? _onAskedToRun;

  /// Whether the runner has closed its stdin, after which nothing is
  /// written.
  var _stdinClosed = false;

  /// Writes [line] to its stdin, unless the runner closed it.
  void write(String line) {
    if (!_stdinClosed) process.stdin.add(utf8.encode(line));
  }

  void kill() => process.kill(ProcessSignal.sigkill);

  /// Closes its stdin and waits for it to exit, killing it after ten
  /// seconds; deletes its folder, which throws a [FileSystemException] when
  /// it can't. Its exit code.
  Future<int> finish() async {
    unlisten();
    _stdinClosed = true;
    unawaited(process.stdin.close().catchError((Object _) {}));
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        kill();
        return process.exitCode;
      },
    );
    // A child `claude` left behind can hold its pipes open after it exits.
    // Then the pipes are let go of, so nothing more is read, copied or
    // kept, and nothing holds this claude, and its token, in memory.
    await Future.wait([_stdoutDone.future, _stderrDone.future])
        .timeout(const Duration(seconds: 2), onTimeout: () => []);
    await Future.wait([_stdout.cancel(), _stderrListener.cancel()]);
    if (!_stdoutDone.isCompleted) _stdoutEnded();
    if (!_stderrDone.isCompleted) _stderrDone.complete();
    _unread.clear();
    await scratch.delete(recursive: true);
    return exitCode;
  }

  /// Ends it at once: kills it and deletes its folder, logging to [log]
  /// when the folder can't be deleted.
  Future<void> end(void Function(String line) log) async {
    kill();
    try {
      await finish();
    } on FileSystemException catch (e) {
      log(
        'claude\'s folder ${scratch.path} could not be deleted: '
        '${e.message}',
      );
    }
  }
}

/// Which of the runner's flags a Claude Code accepts: one case for each
/// version the runner's walls were checked against.
enum ClaudeCodeFlags {
  /// 2.1.311 and later: every flag in [ClaudeCodeLauncher.arguments].
  everyFlag,

  /// 2.1.112, the last release in plain JavaScript, which runs on any Node
  /// (riscv64 among them). It has no `--safe-mode` or `--restricted`; with
  /// the rest, nothing planted in the working directory or its parent
  /// loaded: no CLAUDE.md, skill, agent, command, output style, setting,
  /// hook or `.mcp.json`.
  withoutSafeModeOrRestricted;

  static final _everyFlagFrom = ClaudeCodeVersion.parse('2.1.311')!;
  static final _javaScript = ClaudeCodeVersion.parse('2.1.112')!;
  static final _afterJavaScript = ClaudeCodeVersion.parse('2.1.113')!;

  /// The flags [version] accepts, or null for a version the runner was not
  /// checked against.
  static ClaudeCodeFlags? forVersion(ClaudeCodeVersion version) =>
      version.atLeast(_everyFlagFrom)
      ? everyFlag
      : version.atLeast(_javaScript) && !version.atLeast(_afterJavaScript)
      ? withoutSafeModeOrRestricted
      : null;
}
