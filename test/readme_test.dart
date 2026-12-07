import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the README shows the example the analyzer checks', () {
    final readme = File('README.md').readAsStringSync();
    final shown = RegExp(
      r'```dart\n(.*?)```',
      dotAll: true,
    ).firstMatch(readme)?.group(1);
    expect(
      shown,
      File('example/claude_code_runner_example.dart').readAsStringSync(),
    );
  });
}
