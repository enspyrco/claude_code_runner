import 'dart:convert';
import 'dart:io';

/// `stand_in_anthropic_api <port> <log> <tool> [plain|calls=N]`
/// `[<overload>|every:<failure>]`: a stand-in for the Messages API that logs
/// each request body and `anthropic-beta` header to `<log>` and streams a
/// canned reply. By default the first reply holds a text block and two
/// `tool_use` blocks for `<tool>`, and every later reply is "done". With an
/// [Overload] point, the first reply fails there with `overloaded_error`
/// instead, and the replies after it follow the plan. With `every:` and an
/// [EveryRequestFailure], every request to `/v1/messages` fails that way;
/// with `once:`, only the first does.
Future<void> main(List<String> args) async {
  final port = int.parse(args[0]);
  final log = File(args[1]);
  final tool = args[2];
  final plan = args.length > 3
      ? ReplyPlan.parse(args[3]) ??
            (throw ArgumentError.value(args[3], 'plan', 'plain or calls=N'))
      : const ProposeFirst(1);
  final fault = args.length > 4 ? args[4] : null;
  final onlyOnce = fault != null && fault.startsWith(oncePrefix);
  final failureWord = switch (fault) {
    final f? when f.startsWith(everyPrefix) => f.substring(everyPrefix.length),
    final f? when f.startsWith(oncePrefix) => f.substring(oncePrefix.length),
    _ => null,
  };
  final every = failureWord != null
      ? EveryRequestFailure.parse(failureWord) ??
            (throw ArgumentError.value(
              fault,
              'failure',
              EveryRequestFailure.values
                  .map((f) => '$everyPrefix${f.word} or $oncePrefix${f.word}')
                  .join(' or '),
            ))
      : null;
  final overload = fault != null && every == null
      ? Overload.parse(fault) ??
            (throw ArgumentError.value(
              fault,
              'overload',
              Overload.values.map((o) => o.word).join(' or '),
            ))
      : null;
  var failed = false;
  var n = 0;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('listening $port');
  await for (final req in server) {
    final body = await utf8.decoder.bind(req).join();
    log.writeAsStringSync(
      '${jsonEncode({'path': req.uri.path, 'beta': req.headers.value('anthropic-beta'), 'body': body})}\n',
      mode: FileMode.append,
    );
    if (!req.uri.path.startsWith('/v1/messages') ||
        req.uri.path.contains('count_tokens')) {
      req.response
        ..statusCode = req.uri.path.contains('count_tokens') ? 200 : 404
        ..write('{"input_tokens":1}');
      await req.response.close();
      continue;
    }
    if (every != null && !(onlyOnce && failed)) {
      failed = true;
      await every.answer(req.response);
      continue;
    }
    if (overload != null && !failed) {
      failed = true;
      await _failWithOverload(req.response, overload, tool);
      continue;
    }
    // A request that offers no tools is one Claude Code makes on the side,
    // such as for a session title: it is answered "done" and not counted.
    final offersTools = switch (jsonDecode(body)) {
      {'tools': [_, ...]} => true,
      _ => false,
    };
    if (offersTools) n++;
    final proposes = offersTools && plan.proposesOn(n);
    // Claude Code retries a failed stream as one request with `stream: false`,
    // which takes the whole message as JSON.
    if (jsonDecode(body) case {'stream': false}) {
      req.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'id': 'msg_fake$n',
            'type': 'message',
            'role': 'assistant',
            'model': 'claude-haiku-5-5',
            'content': [
              {'type': 'text', 'text': proposes ? 'Reading both.' : 'done'},
              if (proposes)
                for (final (i, file) in [(1, 'a.txt'), (2, 'b.txt')])
                  {
                    'type': 'tool_use',
                    'id': 'toolu_fake${n}_$i',
                    'name': tool,
                    'input': {'file_path': '/nonexistent/$file'},
                  },
            ],
            'stop_reason': proposes ? 'tool_use' : 'end_turn',
            'stop_sequence': null,
            'usage': {'input_tokens': 10, 'output_tokens': 3},
          }),
        );
      await req.response.close();
      continue;
    }
    final res = req.response
      ..headers.contentType = ContentType('text', 'event-stream');
    void event(String type, Map<String, Object?> data) => res.write(
      'event: $type\ndata: ${jsonEncode({'type': type, ...data})}\n\n',
    );
    event('message_start', {
      'message': {
        'id': 'msg_fake$n',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-haiku-5-5',
        'content': <Object?>[],
        'stop_reason': null,
        'usage': {'input_tokens': 10, 'output_tokens': 1},
      },
    });
    if (proposes) {
      event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
      event('content_block_delta', {
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'Reading both.'},
      });
      event('content_block_stop', {'index': 0});
      for (final (i, file) in [(1, 'a.txt'), (2, 'b.txt')]) {
        event('content_block_start', {
          'index': i,
          'content_block': {
            'type': 'tool_use',
            'id': 'toolu_fake${n}_$i',
            'name': tool,
            'input': <String, Object?>{},
          },
        });
        event('content_block_delta', {
          'index': i,
          'delta': {
            'type': 'input_json_delta',
            'partial_json': jsonEncode({'file_path': '/nonexistent/$file'}),
          },
        });
        event('content_block_stop', {'index': i});
      }
      event('message_delta', {
        'delta': {'stop_reason': 'tool_use', 'stop_sequence': null},
        'usage': {'output_tokens': 30},
      });
    } else {
      event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
      event('content_block_delta', {
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'done'},
      });
      event('content_block_stop', {'index': 0});
      event('message_delta', {
        'delta': {'stop_reason': 'end_turn', 'stop_sequence': null},
        'usage': {'output_tokens': 3},
      });
    }
    event('message_stop', <String, Object?>{});
    await res.close();
  }
}

/// Which replies propose the two tool calls.
sealed class ReplyPlan {
  const ReplyPlan();

  /// `plain` or `calls=N`, or null for anything else.
  static ReplyPlan? parse(String raw) {
    if (raw == plainWord) return const AlwaysText();
    if (raw.startsWith(callsPrefix)) {
      final n = int.tryParse(raw.substring(callsPrefix.length));
      return n == null ? null : ProposeFirst(n);
    }
    return null;
  }

  static const plainWord = 'plain';
  static const callsPrefix = 'calls=';

  /// Whether the [n]th reply (from 1) proposes the calls.
  bool proposesOn(int n);
}

/// Every reply is text.
final class AlwaysText extends ReplyPlan {
  const AlwaysText();

  @override
  bool proposesOn(int n) => false;
}

/// The first [count] replies propose the calls.
final class ProposeFirst extends ReplyPlan {
  const ProposeFirst(this.count);

  final int count;

  @override
  bool proposesOn(int n) => n <= count;
}

/// The `overloaded_error` the API sends, as an HTTP body or an SSE `error`.
const _overloaded = {
  'type': 'error',
  'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
};

/// Answers one request with an overload at [at]: a 529 before any stream,
/// or an SSE `error` event part way through one.
Future<void> _failWithOverload(
  HttpResponse res,
  Overload at,
  String tool,
) async {
  if (at == Overload.http529) {
    res
      ..statusCode = 529
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(_overloaded));
    return res.close();
  }
  res.headers.contentType = ContentType('text', 'event-stream');
  void event(String type, Map<String, Object?> data) => res.write(
    'event: $type\ndata: ${jsonEncode({'type': type, ...data})}\n\n',
  );
  if (at != Overload.beforeStart) {
    event('message_start', {
      'message': {
        'id': 'msg_fake_overloaded',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-haiku-5-5',
        'content': <Object?>[],
        'stop_reason': null,
        'usage': {'input_tokens': 10, 'output_tokens': 1},
      },
    });
  }
  if (at == Overload.afterText ||
      at == Overload.afterBlock ||
      at == Overload.inTool) {
    event('content_block_start', {
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    });
    event('content_block_delta', {
      'index': 0,
      'delta': {'type': 'text_delta', 'text': 'FIRST ATTEMPT TEXT'},
    });
  }
  if (at == Overload.afterBlock || at == Overload.inTool) {
    event('content_block_stop', {'index': 0});
  }
  if (at == Overload.inTool) {
    event('content_block_start', {
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'toolu_fake_overloaded',
        'name': tool,
        'input': <String, Object?>{},
      },
    });
    event('content_block_delta', {
      'index': 1,
      'delta': {'type': 'input_json_delta', 'partial_json': '{"name": "a'},
    });
  }
  res.write('event: error\ndata: ${jsonEncode(_overloaded)}\n\n');
  await res.flush();
  return res.close();
}

/// The prefixes of the fifth argument that name an [EveryRequestFailure]:
/// given to every request, or to the first only.
const everyPrefix = 'every:';
const oncePrefix = 'once:';

/// A way the API fails, given to every request: an HTTP status with the
/// API's error body, or, for [overloadedInStream] and [maxTokens], a stream.
enum EveryRequestFailure {
  overloaded('overloaded', 529, 'overloaded_error', 'Overloaded'),
  overloadedInStream(
    'overloaded-in-stream',
    200,
    'overloaded_error',
    'Overloaded',
  ),
  rateLimited(
    'rate-limited',
    429,
    'rate_limit_error',
    'Number of request tokens has exceeded your per-minute rate limit',
  ),
  serverError('server-error', 500, 'api_error', 'Internal server error'),
  unauthorised('unauthorised', 401, 'authentication_error', 'invalid x-api-key'),
  forbidden(
    'forbidden',
    403,
    'permission_error',
    'Your API key does not have permission to use the specified resource.',
  ),
  modelNotFound(
    'model-not-found',
    404,
    'not_found_error',
    'model: claude-haiku-5-5',
  ),
  badRequest(
    'bad-request',
    400,
    'invalid_request_error',
    'messages.0.content.0.text: text content blocks must be non-empty',
  ),
  promptTooLong(
    'prompt-too-long',
    400,
    'invalid_request_error',
    'prompt is too long: 250000 tokens > 200000 maximum',
  ),
  tooLarge(
    'too-large',
    413,
    'request_too_large',
    'Request exceeds the maximum allowed number of bytes.',
  ),
  billing(
    'billing',
    400,
    'invalid_request_error',
    'Your credit balance is too low to access the Anthropic API.',
  ),
  maxTokens('max-tokens', 200, '', '');

  const EveryRequestFailure(this.word, this.status, this.type, this.message);

  /// The command-line word for this failure.
  final String word;
  final int status;

  /// The API's `error.type`, and its message.
  final String type;
  final String message;

  /// The failure named by [raw], or null for anything else.
  static EveryRequestFailure? parse(String raw) =>
      values.where((f) => f.word == raw).firstOrNull;

  /// Answers one request with this failure.
  Future<void> answer(HttpResponse res) async {
    final body = {
      'type': 'error',
      'error': {'type': type, 'message': message},
    };
    if (this == overloadedInStream || this == maxTokens) {
      res.headers.contentType = ContentType('text', 'event-stream');
      void event(String type, Map<String, Object?> data) => res.write(
        'event: $type\ndata: ${jsonEncode({'type': type, ...data})}\n\n',
      );
      if (this == overloadedInStream) {
        res.write('event: error\ndata: ${jsonEncode(body)}\n\n');
        return res.close();
      }
      event('message_start', {
        'message': {
          'id': 'msg_fake_cut',
          'type': 'message',
          'role': 'assistant',
          'model': 'claude-haiku-5-5',
          'content': <Object?>[],
          'stop_reason': null,
          'usage': {'input_tokens': 10, 'output_tokens': 1},
        },
      });
      event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
      event('content_block_delta', {
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'CUT SHORT'},
      });
      event('content_block_stop', {'index': 0});
      event('message_delta', {
        'delta': {'stop_reason': 'max_tokens', 'stop_sequence': null},
        'usage': {'output_tokens': 64000},
      });
      event('message_stop', <String, Object?>{});
      return res.close();
    }
    res
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set('request-id', 'req_stand_in_$word')
      ..write(jsonEncode(body));
    return res.close();
  }
}

/// Where the first reply fails with `overloaded_error`.
enum Overload {
  /// An HTTP 529 before any stream.
  http529('http529'),

  /// A stream whose first event is the error.
  beforeStart('before-start'),

  /// `message_start`, then the error.
  afterStart('after-start'),

  /// Part of a text block, then the error.
  afterText('after-text'),

  /// A whole text block, then the error.
  afterBlock('after-block'),

  /// A text block and the start of a `tool_use` block, then the error.
  inTool('in-tool');

  const Overload(this.word);

  /// The command-line word for this point.
  final String word;

  /// The point named by [raw], or null for anything else.
  static Overload? parse(String raw) =>
      values.where((o) => o.word == raw).firstOrNull;
}
