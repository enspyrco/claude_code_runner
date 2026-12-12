import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// `recording_claude <claude's arguments>`: stands in for `claude` between a
/// client (the Agent SDK, or the runner) and the real one. It starts the
/// real `claude` with the same arguments and environment, passes stdin,
/// stdout and stderr through unchanged, and writes each to a JSON lines
/// record, with the milliseconds since it started.
///
/// Its own settings come in variables it takes out before recording or
/// passing on, so the record shows only what the client gave:
/// - RECORDER_LOG, the record's path (required);
/// - RECORDER_CLAUDE, the real `claude` (required);
/// - RECORDER_PARENT, the pid of the script the client started (required);
/// - RECORDER_STAND_IN_PORT, when set, sends the real `claude` to a stand-in
///   API on that port, with a fake API key in place of any credential.
///
/// A client may end `claude` with SIGKILL, which can't be passed on, so the
/// client starts a script that runs this in the background and waits for
/// it. A SIGKILL then ends the script, not this; this still holds the real
/// claude's stdin open, so claude doesn't take the kill for the end of its
/// input (on which it fails its open permission prompts and asks the model
/// again). Seeing the script gone, this kills claude and notes `killed`.
///
/// The record's lines: `start` (arguments, working folder, environment with
/// any value whose name looks secret replaced by `<secret>`, and PATH by
/// `<this machine>`), then `in`, `out` and `err`, then `killed` or `exit`.
Future<void> main(List<String> args) async {
  final given = Map.of(Platform.environment);
  String take(String name) =>
      given.remove(name) ?? (throw StateError('$name is not set'));
  final record = File(take('RECORDER_LOG')).openWrite();
  final claude = take('RECORDER_CLAUDE');
  final parent = int.parse(take('RECORDER_PARENT'));
  final port = given.remove('RECORDER_STAND_IN_PORT');

  final clock = Stopwatch()..start();
  void note(String kind, Map<String, Object?> fields) => record.writeln(
    jsonEncode({'ms': clock.elapsedMilliseconds, 'kind': kind, ...fields}),
  );
  note('start', {
    'args': args,
    'cwd': Directory.current.path,
    'env': {
      for (final MapEntry(:key, :value) in given.entries)
        key: _secret.hasMatch(key)
            ? '<secret>'
            // wire-ok: an environment variable's name, as the OS gives it.
            : key == 'PATH'
            ? '<this machine>'
            : value,
    },
  });

  final env = {
    ...given,
    if (port != null) ...{
      'ANTHROPIC_BASE_URL': 'http://127.0.0.1:$port',
      'ANTHROPIC_API_KEY': 'sk-fake',
    },
  };
  if (port != null) env.remove('CLAUDE_CODE_OAUTH_TOKEN');
  final real = await Process.start(
    claude,
    args,
    environment: env,
    includeParentEnvironment: false,
  );

  // SIGCONT does nothing to a running process; sending it fails only once
  // the process is gone and reaped.
  bool parentAlive() => Process.killPid(parent, ProcessSignal.sigcont);
  Future<Never> killClaude() async {
    real.kill(ProcessSignal.sigkill);
    note('killed', {});
    await record.close();
    exit(137);
  }

  Timer.periodic(const Duration(milliseconds: 50), (_) {
    if (!parentAlive()) unawaited(killClaude());
  });

  final passed = <Future<void>>[
    stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          note('in', {'line': _parsed(line)});
          real.stdin.writeln(line);
        })
        .catchError((Object _) {})
        .then((_) async {
          // A client that kills the script closes stdin straight after;
          // that end must not reach claude before the kill does.
          await Future<void>.delayed(const Duration(milliseconds: 300));
          if (!parentAlive()) await killClaude();
          note('stdin closed', {});
          await real.stdin.close().catchError((Object _) {});
        }),
    real.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach(
      (line) {
        note('out', {'line': _parsed(line)});
        stdout.writeln(line);
      },
    ),
    real.stderr.transform(utf8.decoder).forEach((text) {
      note('err', {'text': text});
      stderr.write(text);
    }),
  ];
  final code = await real.exitCode;
  await Future.wait(passed.skip(1));
  note('exit', {'code': code});
  await record.close();
  await stdout.flush();
  exit(code);
}

final _secret = RegExp('KEY|TOKEN|SECRET|PASSWORD|AUTH', caseSensitive: false);

/// [line] as JSON when it is, so the record can be queried; otherwise the
/// text.
Object? _parsed(String line) {
  try {
    return jsonDecode(line);
  } on FormatException {
    return line;
  }
}
