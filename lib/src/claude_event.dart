import 'package:checked_json/checked_json.dart';

import 'claude_model.dart';
import 'run_result.dart';

/// Why a model message stopped, as its `message_delta` says.
enum StopReason {
  endTurn,
  toolUse,
  maxTokens,
  stopSequence,
  pauseTurn,
  refusal,
  contextWindowExceeded,

  /// A reason this code has never seen.
  unknown;

  static StopReason parse(String raw) => switch (raw) {
    'end_turn' => endTurn,
    'tool_use' => toolUse,
    'max_tokens' => maxTokens,
    'stop_sequence' => stopSequence,
    'pause_turn' => pauseTurn,
    'refusal' => refusal,
    'model_context_window_exceeded' => contextWindowExceeded,
    _ => unknown,
  };
}

/// One line of `claude -p --output-format stream-json`, read once here so
/// nothing else reads its keys.
sealed class ClaudeEvent {
  const ClaudeEvent();

  /// [model] is the one asked for, whose context window a result reports.
  static ClaudeEvent parse(String line, {required ClaudeModel model}) {
    final Object? json;
    try {
      json = decodeJsonRefusingDuplicateKeysAndUnsafeIntegers(line);
    } on FormatException {
      return const Unreadable();
    }
    return switch (json) {
      {'type': 'system', 'subtype': 'init', 'tools': final List<Object?> t} =>
        Initialised([for (final tool in t) '$tool']),
      {'type': 'system', 'subtype': 'init'} => const Initialised(['?']),
      {'type': 'system', 'subtype': 'compact_boundary'} => const Compacted(),
      {'type': 'system', 'subtype': String()} => const Notice(),
      {'type': 'stream_event', 'event': final Object? event} => _streamed(
        event,
      ),
      // What an appended message is acknowledged with: a result that spent
      // no time on the API and used no model. Its `num_turns` is no guide:
      // 2.1.326 says 0, 2.1.112 counts the messages so far.
      {
        'type': 'result',
        'subtype': 'success',
        'is_error': false,
        'duration_api_ms': 0,
        'modelUsage': final Object? used,
      }
          when JsonObject.parse(used)?.asUncheckedMap().isEmpty ?? false =>
        const Acknowledged(),
      {
        'type': 'result',
        'subtype': 'success',
        'is_error': false,
        'result': final String text,
      } =>
        Replied(
          text: text,
          usage: _usage(json, model),
          stop: switch (json) {
            {'stop_reason': 'max_tokens' || 'model_context_window_exceeded'} =>
              AnswerStop.cutOff,
            _ => AnswerStop.finished,
          },
        ),
      // An error the call itself reports, such as `Not logged in`, comes as
      // a `success` whose `is_error` is true and whose result says why.
      {'type': 'result', 'is_error': true, 'result': final String why}
          when why.isNotEmpty =>
        Unanswered(_words(why)),
      {'type': 'result', 'subtype': final String subtype} => Unanswered(
        subtype,
      ),
      {'type': 'result'} => const Unanswered('result of no kind'),
      {'type': 'rate_limit_event', 'rate_limit_info': final Object? info} =>
        RateLimited(_rateLimits(info)),
      // Claude Code's own message for a seat over its limit, from model
      // `<synthetic>`, carries the limits it was refused under.
      {
        'type': 'assistant',
        'api_error': 'usage_limit_reached',
        'api_error_params': {'rate_limit_info': final Object? info},
      } =>
        UsageLimitReached(_rateLimits(info)),
      // Its message for any other API failure its retries did not fix.
      {'type': 'assistant', 'is_api_error_message': true} => ApiErrorReported(
        category: ApiErrorCategory.parse(switch (json) {
          {'error': final String category} => category,
          _ => null,
        }),
        cause: switch (json) {
          {'api_error': final String cause} => ApiErrorCause.parse(cause),
          _ => null,
        },
        status: switch (json) {
          {'api_error_status': final int status} => status,
          _ => null,
        },
      ),
      {'type': 'assistant', 'message': {'content': final List<Object?> blocks}}
          when blocks.any(
            (b) => switch (b) {
              {'type': 'tool_use'} => true,
              _ => false,
            },
          ) =>
        const AssistantSpoke(callsTools: true),
      {'type': 'assistant'} => const AssistantSpoke(callsTools: false),
      _ when JsonObject.parse(json) != null => const Other(),
      _ => const Unreadable(),
    };
  }

  static ClaudeEvent _streamed(Object? event) => switch (event) {
    {'type': 'message_start', 'message': {'usage': final Object? usage}} =>
      MessageStarted(usage),
    {'type': 'message_start'} => const MessageStarted(null),
    {
      'type': 'content_block_start',
      'index': final int index,
      'content_block': {
        'type': 'tool_use',
        'id': final String id,
        'name': final String name,
        'input': final Object? input,
      },
    } =>
      ToolCallStarted(index: index, id: id, name: name, input: input),
    {
      'type': 'content_block_delta',
      'delta': {'type': 'text_delta', 'text': final String text},
    } =>
      TextArriving(text),
    {
      'type': 'content_block_delta',
      'index': final int index,
      'delta': {'type': 'input_json_delta', 'partial_json': final String json},
    } =>
      ToolInputArriving(index: index, json: json),
    {'type': 'message_delta'} => MessageDelta(
      stopReason: switch (event) {
        {'delta': {'stop_reason': final String reason}} => (
          reason: StopReason.parse(reason),
          wire: reason,
        ),
        _ => null,
      },
      output: switch (event) {
        {'usage': {'output_tokens': final int output}} => output,
        _ => null,
      },
      thinking: switch (event) {
        {'usage': final Object? usage} => _thinking(usage),
        _ => null,
      },
    ),
    {'type': 'message_stop'} => const MessageStopped(),
    _ => const Other(),
  };

  /// What one streamed model message spent: [start] is the usage its start
  /// reported, and [output] and [thinking] its tokens out as its end
  /// reported them. Null when they say nothing readable.
  static RunUsage? streamUsage(Object? start, int? output, int? thinking) =>
      switch (start) {
        {
          'input_tokens': final int input,
          'cache_read_input_tokens': final int cacheRead,
          'output_tokens': final int started,
        } =>
          RunUsage(
            input: input,
            cacheRead: cacheRead,
            output: output ?? started,
            cacheCreation: switch (start) {
              {'cache_creation_input_tokens': final int created} => created,
              _ => null,
            },
            thinking: thinking,
          ),
        _ => null,
      };

  /// The part of a usage's tokens out spent thinking, or null when it does
  /// not say.
  static int? _thinking(Object? usage) => switch (usage) {
    {'output_tokens_details': {'thinking_tokens': final int thinking}} =>
      thinking,
    _ => null,
  };

  /// A `rate_limit_event`'s `rate_limit_info`, every part of it it can read.
  static RateLimits _rateLimits(Object? info) {
    RateLimitWindow? window(Object? raw) => switch (raw) {
      {'status': final String status} => RateLimitWindow(
        status: _parseStatus(status),
        utilisation: switch (raw) {
          {'utilization': final num used} => used.toDouble(),
          _ => null,
        },
        resetsAt: _time(raw),
      ),
      _ => null,
    };
    final windows = switch (info) {
      {'unifiedWindows': final Object? windows} => windows,
      _ => null,
    };
    return RateLimits(
      status: switch (info) {
        {'status': final String status} => _parseStatus(status),
        _ => RateLimitStatus.unknown,
      },
      window: switch (info) {
        {'rateLimitType': final String kind} => _parseWindowKind(kind),
        _ => RateLimitWindowKind.unknown,
      },
      resetsAt: _time(info),
      fiveHour: switch (windows) {
        {'five_hour': final Object? w} => window(w),
        _ => null,
      },
      sevenDay: switch (windows) {
        {'seven_day': final Object? w} => window(w),
        _ => null,
      },
    );
  }

  static RateLimitStatus _parseStatus(String raw) => switch (raw) {
    'allowed' => RateLimitStatus.allowed,
    'allowed_warning' => RateLimitStatus.allowedWarning,
    'rejected' => RateLimitStatus.rejected,
    _ => RateLimitStatus.unknown,
  };

  static RateLimitWindowKind _parseWindowKind(String raw) => switch (raw) {
    'five_hour' => RateLimitWindowKind.fiveHour,
    'seven_day' => RateLimitWindowKind.sevenDay,
    _ => RateLimitWindowKind.unknown,
  };

  /// A `resetsAt`, in seconds since the epoch, as a time; null when absent
  /// or outside what a [DateTime] can hold.
  static DateTime? _time(Object? raw) => switch (raw) {
    {'resetsAt': final int seconds} when seconds.abs() <= _latestSeconds =>
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
    _ => null,
  };

  /// The furthest a [DateTime] reaches either side of the epoch, in seconds.
  static const _latestSeconds = 8640000000000;

  /// What a result says the run spent, or null when it says nothing
  /// readable. The last of `usage.iterations` is the last model call, whose
  /// input is how full the context was; the run's totals stand in when no
  /// iteration is listed. Claude Code's own context counts: the model read
  /// it.
  static RunUsage? _usage(Object? result, ClaudeModel model) {
    final last = switch (result) {
      {'usage': {'iterations': [..., final Object? last]}}
          when JsonObject.parse(last) != null =>
        last,
      {'usage': final Object? usage} => usage,
      _ => null,
    };
    final window = switch (result) {
      {'modelUsage': final Object? byModel} => switch (JsonObject.parse(byModel)
          ?.asUncheckedMap()[model.value]) {
        {'contextWindow': final int window} => window,
        _ => null,
      },
      _ => null,
    };
    return switch (last) {
      {
        'input_tokens': final int input,
        'cache_read_input_tokens': final int cacheRead,
        'output_tokens': final int output,
      } =>
        RunUsage(
          input: input,
          cacheRead: cacheRead,
          output: output,
          cacheCreation: switch (last) {
            {'cache_creation_input_tokens': final int created} => created,
            _ => null,
          },
          thinking: _thinking(last),
          contextWindow: window,
        ),
      _ => null,
    };
  }

  /// A refusal is kept for good, so a few words, not a body.
  static String _words(String text) =>
      text.length <= 200 ? text : '${text.substring(0, 200)}…';
}

/// Claude Code started and offers [tools]: exactly the offered ones.
/// An init that lists no tools field reads as offering one, `?`, so a
/// changed format fails closed.
final class Initialised extends ClaudeEvent {
  const Initialised(this.tools);
  final List<String> tools;
}

/// Claude Code appended a message without asking the model anything.
final class Acknowledged extends ClaudeEvent {
  const Acknowledged();
}

/// A model message began; [usage] is what its start says it spent.
final class MessageStarted extends ClaudeEvent {
  const MessageStarted(this.usage);
  final Object? usage;
}

/// A piece of the reply's text as it streams.
final class TextArriving extends ClaudeEvent {
  const TextArriving(this.text);
  final String text;
}

/// The model began calling the tool [name] as call [id], in the message's
/// block [index], its input starting as [input].
final class ToolCallStarted extends ClaudeEvent {
  const ToolCallStarted({
    required this.index,
    required this.id,
    required this.name,
    required this.input,
  });
  final int index;
  final String id;
  final String name;
  final Object? input;
}

/// A piece of the JSON input of the call in block [index].
final class ToolInputArriving extends ClaudeEvent {
  const ToolInputArriving({required this.index, required this.json});
  final int index;
  final String json;
}

/// The end of a model message: why it stopped, as read and as Claude Code
/// spelled it, its tokens out, and those of them spent thinking, each when
/// said.
final class MessageDelta extends ClaudeEvent {
  const MessageDelta({
    required this.stopReason,
    required this.output,
    required this.thinking,
  });
  final ({StopReason reason, String wire})? stopReason;
  final int? output;
  final int? thinking;
}

/// The seat's rate limits, as they stood for this run.
final class RateLimited extends ClaudeEvent {
  const RateLimited(this.rateLimits);
  final RateLimits rateLimits;
}

/// A model message is complete.
final class MessageStopped extends ClaudeEvent {
  const MessageStopped();
}

/// The run is over and [text] is the whole reply.
final class Replied extends ClaudeEvent {
  const Replied({required this.text, required this.usage, required this.stop});
  final String text;
  final RunUsage? usage;
  final AnswerStop stop;
}

/// The run is over without a reply, because [why].
final class Unanswered extends ClaudeEvent {
  const Unanswered(this.why);
  final String why;
}

/// Claude Code refused to ask the model because the seat is over its limit,
/// under [rateLimits]. They carry no window's use, as a `rate_limit_event`
/// does.
final class UsageLimitReached extends ClaudeEvent {
  const UsageLimitReached(this.rateLimits);
  final RateLimits rateLimits;
}

/// Claude Code's own message for an API failure, from model `<synthetic>`:
/// its [category], [cause] and HTTP [status]. Not a model turn. It ends the
/// run when a result that is an error follows it.
final class ApiErrorReported extends ClaudeEvent {
  const ApiErrorReported({
    required this.category,
    required this.cause,
    required this.status,
  });
  final ApiErrorCategory category;
  final ApiErrorCause? cause;
  final int? status;
}

/// A line that is not a JSON object.
final class Unreadable extends ClaudeEvent {
  const Unreadable();
}

/// Claude Code replaced the conversation with a summary of it, so the model
/// no longer reads the messages it was given. `DISABLE_AUTO_COMPACT`
/// should stop it; this is the check that it did.
final class Compacted extends ClaudeEvent {
  const Compacted();
}

/// A system event other than init, such as a status or 2.1.323's
/// `ui_invalidate` ahead of init: Claude Code's own, never a model turn,
/// so it may come before init.
final class Notice extends ClaudeEvent {
  const Notice();
}

/// An assistant message as Claude Code reports it, one finished block at a
/// time: the model was asked. [callsTools] when the block is a tool call.
final class AssistantSpoke extends ClaudeEvent {
  const AssistantSpoke({required this.callsTools});
  final bool callsTools;
}

/// Any other event.
final class Other extends ClaudeEvent {
  const Other();
}
