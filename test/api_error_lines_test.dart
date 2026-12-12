import 'dart:convert';
import 'dart:io';

import 'package:claude_code_runner/claude_code_runner.dart';
import 'package:test/test.dart';

import 'fake_claude.dart';

/// Experiment 44's recordings of Claude Code 2.1.332 when the API fails
/// for good, replayed through the runner.
void main() {
  late FakeClaude fake;

  setUp(() async => fake = await FakeClaude.create());
  tearDown(() => fake.delete());

  /// The lines of a recorded case after its init, as the runner's fake
  /// prints them: the model's stream, Claude Code's retries, its messages
  /// and its result. The replay's own `WROTE` and `EXIT` lines are not
  /// JSON, and are left out.
  List<String> recorded(
    String name, {
    String experiment = 'claude_code_api_error_lines',
  }) => [
    for (final line in File(
      'experiments/$experiment/raw/$name.out.jsonl',
    ).readAsLinesSync().skipWhile((l) => !l.contains('"subtype":"init"')))
      if (line.startsWith('{'))
        if (jsonDecode(line)
            case {'type': 'assistant' || 'result' || 'stream_event'} ||
                {'type': 'system', 'subtype': 'api_retry'})
          line,
  ];

  final cases =
      <String, (ApiErrorCategory, ApiErrorCause?, int?, ApiFailureKind)>{
        'overloaded': (ApiErrorCategory.serverError, null, 529, .temporary),
        'overloaded-default-retries': (
          ApiErrorCategory.serverError,
          null,
          529,
          .temporary,
        ),
        'overloaded-in-stream': (
          ApiErrorCategory.unknown,
          null,
          null,
          .unknown,
        ),
        'rate-limited': (ApiErrorCategory.rateLimit, null, 429, .temporary),
        'server-error': (ApiErrorCategory.serverError, null, 500, .temporary),
        'unauthorised': (
          ApiErrorCategory.authenticationFailed,
          null,
          401,
          .setup,
        ),
        'forbidden': (ApiErrorCategory.authenticationFailed, null, 403, .setup),
        'model-not-found': (ApiErrorCategory.modelNotFound, null, 404, .setup),
        'bad-request': (ApiErrorCategory.unknown, null, 400, .conversation),
        'prompt-too-long': (
          ApiErrorCategory.invalidRequest,
          null,
          400,
          .conversation,
        ),
        'too-large': (
          ApiErrorCategory.invalidRequest,
          null,
          413,
          .conversation,
        ),
        'billing': (ApiErrorCategory.billingError, null, 400, .setup),
      };

  // Claude Code continues a reply cut by max_tokens with a message of its
  // own; the runner ends the run at the cut, so neither the continuation
  // nor the error after the last one is reached.
  for (final name in ['once-max-tokens', 'max-tokens']) {
    test('$name ends Answered at the cut, with only the text given', () async {
      final (ended, reported) = await fake.ask(
        fake.script([init([]), ...recorded(name)]),
      );
      expect(
        ended.result,
        isA<Answered>()
            .having((a) => a.text, 'text', 'CUT SHORT')
            .having((a) => a.stop, 'stop', AnswerStop.cutOff)
            .having((a) => a.kept, 'kept', isNull),
      );
      expect(reported, ['CUT SHORT']);
    });
  }

  for (final MapEntry(key: name, value: (category, cause, status, kind))
      in cases.entries) {
    test('$name ends ApiFailed, ${kind.name}', () async {
      final (ended, _) = await fake.ask(
        fake.script([init([]), ...recorded(name)]),
      );
      final failed = switch (ended.result) {
        final ApiFailed f => f,
        final other => fail('not ApiFailed: $other'),
      };
      expect(failed.category, category);
      expect(failed.cause, cause);
      expect(failed.status, status);
      expect(failed.kind, kind);
      expect(failed.asked, isTrue);
      expect(failed.why, startsWith('claude: '));
    });
  }

  test('a cause this code has never seen is read as none, and the category '
      'decides', () async {
    final (ended, _) = await fake.ask(
      fake.script([
        init([]),
        jsonEncode({
          'type': 'assistant',
          'message': {
            'model': '<synthetic>',
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': 'API Error: something new'},
            ],
          },
          'error': 'overloaded',
          'is_api_error_message': true,
          'api_error': 'something_new',
        }),
        result('API Error: something new', error: true),
      ]),
    );
    expect(
      ended.result,
      isA<ApiFailed>()
          .having((f) => f.cause, 'cause', isNull)
          .having((f) => f.category, 'category', ApiErrorCategory.overloaded)
          .having((f) => f.kind, 'kind', ApiFailureKind.temporary),
    );
  });

  // Claude Code checks the sign-in only when the model is asked: the
  // planted message is acknowledged as usual, and the failure follows the
  // question, with no status, since no request was sent.
  test('signed out, planted messages are acknowledged and the question '
      'fails, asked, with no status', () async {
    final lines = recorded(
      'planted',
      experiment: 'claude_code_signed_out_lines',
    );
    final log = <String>[];
    final (ended, _) = await fake.ask(
      fake.script([
        init([]),
        // The recording's acknowledgement of the planted message is the
        // fake's own; the rest answers the question.
        ...lines.skipWhile((l) => !l.contains('"is_api_error_message"')),
      ]),
      planted: [UserMessage.text('a'), AssistantMessage.text('b')],
      question: UserMessage.text('c'),
      log: log,
    );
    expect(lines.first, contains('"num_turns":0'));
    expect(
      ended.result,
      isA<ApiFailed>()
          .having((f) => f.asked, 'asked', isTrue)
          .having(
            (f) => f.category,
            'category',
            ApiErrorCategory.authenticationFailed,
          )
          .having((f) => f.cause, 'cause', isNull)
          .having((f) => f.status, 'status', isNull)
          .having((f) => f.kind, 'kind', ApiFailureKind.setup)
          .having((f) => f.why, 'why', contains('Not logged in')),
    );
    expect(log, isNot(anyElement(contains('ALARM'))));
  });

  test('an API failure while messages are appended is not an alarm, and '
      'says the model was not asked', () async {
    final log = <String>[];
    final (ended, _) = await fake.ask(
      fake.script(
        [init([]), result('ok')],
        onAppend: [
          jsonEncode({
            'type': 'assistant',
            'message': {
              'model': '<synthetic>',
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': 'Not logged in'},
              ],
            },
            'error': 'authentication_failed',
            'is_api_error_message': true,
          }),
          result('Not logged in', error: true),
        ],
      ),
      planted: [UserMessage.text('a'), AssistantMessage.text('b')],
      question: UserMessage.text('c'),
      log: log,
    );
    expect(
      ended.result,
      isA<ApiFailed>()
          .having((f) => f.asked, 'asked', isFalse)
          .having((f) => f.kind, 'kind', ApiFailureKind.setup),
    );
    expect(log, isNot(anyElement(contains('ALARM'))));
  });

  test(
    'an error result with no API failure message stays claudeCodeError',
    () async {
      final (ended, _) = await fake.ask(
        fake.script([init([]), result('something else', error: true)]),
      );
      expect(
        ended.result,
        isA<Failed>().having(
          (f) => f.reason,
          'reason',
          FailureReason.claudeCodeError,
        ),
      );
    },
  );

  test('every category and cause spells a distinct wire value', () {
    final categories = [for (final c in ApiErrorCategory.values) c.wire];
    expect(categories.toSet(), hasLength(categories.length));
    final causes = [for (final c in ApiErrorCause.values) c.wire];
    expect(causes.toSet(), hasLength(causes.length));
    expect(causes, hasLength(41));
    for (final c in ApiErrorCause.values) {
      expect(ApiErrorCause.parse(c.wire), c);
    }
  });
}
