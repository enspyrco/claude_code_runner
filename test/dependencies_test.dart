import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('depends on no is_ package at run time', () {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync());
    // A pubspec whose dependencies can't be read fails here, rather than
    // passing as though it named none.
    final names = switch (pubspec) {
      {'dependencies': final Map<Object?, Object?> dependencies} => [
        for (final name in dependencies.keys) '$name',
      ],
      _ => fail('pubspec.yaml has no dependencies map to check'),
    };
    expect(names, contains('checked_json'), reason: 'the check read them');
    expect(names, isNot(anyElement(startsWith('is_'))));
  });
}
