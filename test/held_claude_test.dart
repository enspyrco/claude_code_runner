import 'dart:io';

import 'package:checked_json/checked_json.dart';
import 'package:claude_code_runner/claude_code_runner.dart';
import 'package:test/test.dart';

import 'fake_claude.dart';

void main() {
  late FakeClaude fake;

  setUp(() async => fake = await FakeClaude.create());
  tearDown(() => fake.delete());

  Future<WaitingClaude> start(String claude, {List<String>? log}) async =>
      switch (await WaitingClaude.start(
        setup(),
        fake.launcher(claude, log: log),
      )) {
        Started(:final claude) => claude,
        final other => fail('not started: $other'),
      };

  Answered answered(RunEnded ended) => switch (ended.result) {
    final Answered a => a,
    final other => fail('not Answered: $other'),
  };

  const deadline = Duration(seconds: 10);

  test('a waiting claude answers its MCP server before any run takes '
      'it', () async {
    final waiting = await start(fake.script([init([]), result('ok')]));
    await fake.until(() => fake.starts.isNotEmpty);
    // Listed the tools already; the run's own check finds it connected.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final ended = await waiting.run(
      const [],
      UserMessage.text('hi'),
      deadline: deadline,
    );
    expect(answered(ended).text, 'ok');
    expect(fake.reads, hasLength(1));
  });

  test('a whole answer is kept only when asked, holding what was written '
      'and the reply', () async {
    final claude = fake.sessionScript();
    final first = await start(claude);
    final ended = await first.run(
      [UserMessage.text('a'), AssistantMessage.text('b')],
      UserMessage.text('c'),
      deadline: deadline,
      keepAfterAnswer: true,
    );
    final reply = answered(ended);
    final kept = reply.kept!;
    expect(kept.held, [
      UserMessage.text('a'),
      AssistantMessage.text('b'),
      UserMessage.text('c'),
      AssistantMessage.text(reply.text),
    ]);
    expect(kept.hasExited, isFalse);
    expect(ended.folderLeft, isNull);

    final next = await kept.run(const [
      TextBlock('d'),
      TextBlock('e'),
    ], deadline: deadline);
    final second = answered(next);
    expect(second.kept, isNull, reason: 'not asked to keep it again');
    final [pid, n] = second.text.split(' ').skip(1).toList();
    expect(pid, reply.text.split(' ')[1], reason: 'the same claude answered');
    expect(n, '2');
    // Only the new message was written, as one message of a block each.
    expect(fake.messagesTo(pid).last, {
      'type': 'user',
      'message': {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': 'd'},
          {'type': 'text', 'text': 'e'},
        ],
      },
    });
    await fake.until(() => !alive(pid));
  });

  test('without being asked, a whole answer ends its claude', () async {
    final waiting = await start(fake.sessionScript());
    final ended = await waiting.run(
      const [],
      UserMessage.text('hi'),
      deadline: deadline,
    );
    expect(answered(ended).kept, isNull);
    final pid = fake.starts.single.pid;
    await fake.until(() => !alive(pid));
  });

  for (final (what, script) in [
    ('a cut-off answer', (FakeClaude f) => f.sessionScript(cutOff: true)),
    ('an error', (FakeClaude f) => f.sessionScript(error: true)),
  ]) {
    test('$what is never kept', () async {
      final waiting = await start(script(fake));
      final ended = await waiting.run(
        const [],
        UserMessage.text('hi'),
        deadline: deadline,
        keepAfterAnswer: true,
      );
      expect(switch (ended.result) {
        Answered(:final kept) => kept,
        _ => null,
      }, isNull);
      final pid = fake.starts.single.pid;
      await fake.until(() => !alive(pid));
    });
  }

  test('a held claude is taken once', () async {
    final waiting = await start(fake.script([init([]), result('ok')]));
    await waiting.run(const [], UserMessage.text('hi'), deadline: deadline);
    expect(
      () => waiting.run(const [], UserMessage.text('hi'), deadline: deadline),
      throwsA(isA<ClaudeTakenTwice>()),
    );
    expect(waiting.end, throwsA(isA<ClaudeTakenTwice>()));
  });

  test('a held claude that exited before its run fails it without asking '
      'the model', () async {
    final waiting = await start(fake.script([init([])], exit: 0));
    final pid = fake.starts.isEmpty ? null : fake.starts.single.pid;
    // The stand-in exits once stdin closes or a message comes; kill it.
    await fake.until(() => fake.starts.isNotEmpty);
    Process.killPid(int.parse(pid ?? fake.starts.single.pid));
    await fake.until(() => waiting.hasExited);
    final ended = await waiting.run(
      const [],
      UserMessage.text('hi'),
      deadline: deadline,
    );
    expect(
      ended.result,
      isA<Failed>()
          .having((f) => f.reason, 'reason', FailureReason.heldClaudeExited)
          .having((f) => f.asked, 'asked', isFalse),
    );
  });

  test('ending a held claude kills it and deletes its folder', () async {
    final waiting = await start(fake.script([init([]), result('ok')]));
    await fake.until(() => fake.starts.isNotEmpty);
    final started = fake.starts.single;
    await waiting.end();
    expect(alive(started.pid), isFalse);
    expect(Directory(started.scratch).existsSync(), isFalse);
  });

  test('a held claude says what it was started for, and when', () async {
    final before = DateTime.now();
    final waiting = await start(fake.script([init([]), result('ok')]));
    expect(waiting.setup, setup());
    expect(waiting.started.isBefore(before), isFalse);
    await waiting.end();
  });

  test('setups are equal when all four parts are', () {
    final tool = OfferedTool(
      name: ToolName.of('t'),
      description: 'd',
      inputSchema: JsonObject.of({'type': 'object'}),
    );
    expect(setup(tools: [tool]), setup(tools: [tool]));
    expect(setup(tools: [tool]).hashCode, setup(tools: [tool]).hashCode);
    expect(setup(), isNot(setup(tools: [tool])));
    expect(setup(), isNot(setup(systemPrompt: 'other')));
    expect(
      setup(),
      isNot(setup(model: ClaudeModel.parse('claude-sonnet-5-5'))),
    );
  });
}
