import 'dart:io';

import 'package:checked_json/checked_json.dart';

import 'claude_message.dart';
import 'claude_code_process.dart';

/// What one run spent, as Claude Code reports it. [input], [cacheCreation]
/// and [cacheRead] together are the prompt the model read; [thinking] is
/// the part of [output] spent thinking; [contextWindow] is the model's
/// window. Each `int?` is null when Claude Code did not say it.
final class RunUsage {
  const RunUsage({
    required this.input,
    required this.cacheRead,
    required this.output,
    this.cacheCreation,
    this.thinking,
    this.contextWindow,
  });

  final int input;
  final int cacheRead;
  final int output;
  final int? cacheCreation;
  final int? thinking;
  final int? contextWindow;

  /// Every token of the prompt the model read, cached or not.
  int get prompt => input + (cacheCreation ?? 0) + cacheRead;
}

/// Whether a seat may be used, as a rate limit says.
enum RateLimitStatus {
  allowed,
  allowedWarning,
  rejected,

  /// A status this code has never seen.
  unknown,
}

/// One of a seat's usage windows.
enum RateLimitWindowKind {
  fiveHour,
  sevenDay,

  /// A window this code has never seen.
  unknown,
}

/// How much of one window is used: [utilisation] from 0 to 1, and when it
/// resets. Each is null when Claude Code did not say it.
final class RateLimitWindow {
  const RateLimitWindow({
    required this.status,
    required this.utilisation,
    required this.resetsAt,
  });

  final RateLimitStatus status;
  final double? utilisation;
  final DateTime? resetsAt;
}

/// A seat's rate limits as Claude Code's `rate_limit_event` gives them:
/// whether it may be used, by which window, when that window resets, and
/// each window it reported. A window is null when it was not reported:
/// a refusal has been seen to report the seven-day window alone.
final class RateLimits {
  const RateLimits({
    required this.status,
    required this.window,
    required this.resetsAt,
    required this.fiveHour,
    required this.sevenDay,
  });

  final RateLimitStatus status;
  final RateLimitWindowKind window;
  final DateTime? resetsAt;
  final RateLimitWindow? fiveHour;
  final RateLimitWindow? sevenDay;
}

/// How a whole answer ended.
enum AnswerStop {
  /// The model finished its turn.
  finished,

  /// A token limit or a full context stopped it partway.
  cutOff,
}

/// One call the model proposed to an offered tool. Nothing ran.
final class ToolCall {
  const ToolCall({required this.id, required this.name, required this.input});

  final ToolCallId id;
  final ToolName name;
  final JsonObject input;
}

/// Why a run failed. The ones that are [isAlarm] mean a wall did not hold
/// as it should, not that Claude Code or the model had a bad moment.
enum FailureReason {
  heldClaudeExited('a held claude had exited before it was run'),
  claudeCodeExited('claude code exited'),
  stopped('the caller stopped the run'),
  toolsNeverListed('claude code exited before it asked for the tools'),
  mcpStatusUnsaid('claude code did not say which MCP tools it offers'),
  mcpServerNotConnected('the runner\'s MCP server did not connect in time'),
  otherMcpTools('claude code offers MCP tools other than those asked for'),
  otherMcpServers('claude code offers MCP servers other than the runner\'s'),
  otherToolsOffered('claude code offered tools other than those asked for'),
  otherToolsOfferedAfterAsking(
    'claude code offered tools other than those asked for, after the '
    'messages were written',
    isAlarm: true,
  ),
  initUnsaid('claude code did not say which tools it offers'),
  unexpectedAcknowledgement(
    'claude code acknowledged a message it was not waiting on',
  ),
  askedBeforeEveryMessage(
    'claude code asked the model before every message was written',
    isAlarm: true,
  ),
  askedAgainAfterTools(
    'the model called tools, and claude code asked the model again',
  ),
  toolNotOffered('the model called a tool that was not offered'),
  repeatedToolCall('a second tool call started in the same block'),
  askedToRunTool(
    'claude code asked the runner to run a tool, which it is never allowed',
    isAlarm: true,
  ),
  inputForUnseenCall('input arrived for a tool call never seen to start'),
  toolsWithoutToolUse('the model called tools but stopped for another reason'),
  replyRepairedAfterOverload(
    'the API overloaded mid-reply, and claude code repaired the reply in a '
    'way the runner does not follow',
  ),
  unreadableCallId('the model called a tool with an unreadable id'),
  unreadableInput('the model called a tool with unreadable input'),
  compacted('claude code summarised the conversation in place of it'),
  claudeCodeError('claude code reported an error'),
  notStarted('claude code did not start');

  const FailureReason(this.description, {this.isAlarm = false});

  final String description;
  final bool isAlarm;
}

/// How a run ended. [Failed] and [DeadlineHit] say whether the model was
/// asked yet: until the last message is written Claude Code has asked the
/// model nothing, so nothing has left the machine.
sealed class RunResult {
  const RunResult();
}

/// The model answered in whole: its [text], what it spent, how it stopped,
/// and the seat's [rateLimits] when Claude Code said them. [kept] is the
/// claude that answered, still running, when the run asked to keep it and
/// the answer [AnswerStop.finished]; its next run continues this
/// conversation.
final class Answered extends RunResult {
  const Answered({
    required this.text,
    required this.usage,
    required this.stop,
    this.rateLimits,
    this.kept,
  });

  final String text;
  final RunUsage? usage;
  final AnswerStop stop;
  final RateLimits? rateLimits;
  final AnsweredClaude? kept;
}

/// The model's message called offered tools, which did not run: Claude
/// Code asked to run them, was never answered, and was ended. [usage] has
/// no context window, which Claude Code says only at a whole answer.
/// [rateLimits] are null when Claude Code did not say them in the moment
/// the run waits for them after the message, and always under
/// [ClaudeCodeFlags.withoutSafeModeOrRestricted], where no wait is made:
/// there null means not asked, not that the seat had none.
final class ToolsProposed extends RunResult {
  const ToolsProposed({
    required this.text,
    required this.calls,
    required this.usage,
    this.rateLimits,
  });

  final String text;
  final List<ToolCall> calls;
  final RunUsage? usage;
  final RateLimits? rateLimits;
}

/// The seat is over its limit, so the model was never reached: Claude Code
/// said so with a rejecting rate limit, then an error. [rateLimits] say
/// which window and when it resets.
final class Refused extends RunResult {
  const Refused({required this.rateLimits, required this.why});

  final RateLimits rateLimits;
  final String why;
}

/// The run failed for [reason], [why] saying more.
final class Failed extends RunResult {
  const Failed({required this.reason, required this.why, required this.asked});

  final FailureReason reason;
  final String why;
  final bool asked;
}

/// The run was still going at its [deadline], and was killed.
final class DeadlineHit extends RunResult {
  const DeadlineHit({required this.deadline, required this.asked});

  final Duration deadline;
  final bool asked;
}

/// How a run ended: its [result]; the tools Claude Code's init listed, or
/// null when it never said; and the folder the claude kept its home,
/// config and system prompt in when it could not be deleted after, so
/// something of the run is still on disk.
typedef RunEnded = ({
  RunResult result,
  List<String>? initTools,
  Directory? folderLeft,
});
