import 'dart:convert';

import 'package:claude_code_runner/claude_code_runner.dart';
import 'package:test/test.dart';

final secret = 'sk-ant-oat01-${'x' * 95}';

void main() {
  test('reads a setup token', () {
    final c = ClaudeCodeSignIn.parse(
      jsonEncode({'kind': 'claude-code-setup-token', 'token': secret}),
    );
    expect((c as ClaudeCodeSetupToken).token, secret);
    expect('$c', isNot(contains(secret)));
  });

  for (final (name, raw) in [
    ('not JSON', 'nope'),
    ('no kind', '{}'),
    ('another kind', '{"kind":"api-key","token":"$secret"}'),
    ('a short token', '{"kind":"claude-code-setup-token","token":"abc"}'),
    (
      'a token with a newline',
      '{"kind":"claude-code-setup-token","token":"${secret.substring(1)}\\n"}',
    ),
    (
      'a field more',
      '{"kind":"claude-code-setup-token","token":"$secret","x":1}',
    ),
    ('no token', '{"kind":"claude-code-setup-token"}'),
  ]) {
    test('refuses $name, never saying the secret', () {
      expect(
        () => ClaudeCodeSignIn.parse(raw),
        throwsA(
          isA<FormatException>().having(
            (e) => '$e',
            'message',
            isNot(contains('x' * 20)),
          ),
        ),
      );
    });
  }

  test('a setup token is equal to the same token only', () {
    final a = ClaudeCodeSetupToken.parse(secret);
    expect(a, ClaudeCodeSetupToken.parse(secret));
    expect(a, isNot(ClaudeCodeSetupToken.parse('sk-ant-oat01-${'y' * 95}')));
  });
}
