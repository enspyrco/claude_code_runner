import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('depends on no is_ package at run time', () {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync());
    final names = switch (pubspec) {
      {'dependencies': final Map<Object?, Object?> dependencies} => [
        for (final name in dependencies.keys) '$name',
      ],
      _ => const <String>[],
    };
    expect(names, isNot(anyElement(startsWith('is_'))));
  });
}
