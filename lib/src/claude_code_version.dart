import 'dart:io';

/// Runs a program to completion; [Process.run] unless a test passes another.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
  bool includeParentEnvironment,
});

/// A Claude Code version, `major.minor.patch`, as `claude --version`
/// reports it.
final class ClaudeCodeVersion {
  const ClaudeCodeVersion._(this.major, this.minor, this.patch);

  /// The version [raw] begins with, such as `2.1.332 (Claude Code)`, or
  /// null when it begins with none.
  static ClaudeCodeVersion? parse(String raw) {
    final m = _version.firstMatch(raw.trim());
    if (m == null) return null;
    // Null for a part too large for an int, as for any other non-version.
    return switch ([for (var i = 1; i <= 3; i++) int.tryParse(m.group(i)!)]) {
      [final major?, final minor?, final patch?] => ClaudeCodeVersion._(
        major,
        minor,
        patch,
      ),
      _ => null,
    };
  }

  static final _version = RegExp(r'^(\d+)\.(\d+)\.(\d+)\b');

  /// The version [executable] reports, found on [path], or null when it
  /// does not run or says something else.
  static Future<ClaudeCodeVersion?> of(
    String executable, {
    String? path,
    ProcessRunner run = Process.run,
  }) async {
    try {
      final r = await run(
        executable,
        ['--version'],
        environment: {'PATH': path ?? Platform.environment['PATH'] ?? ''},
        includeParentEnvironment: false,
      );
      if (r.exitCode != 0) return null;
      return parse('${r.stdout}');
    } on ProcessException {
      return null;
    }
  }

  final int major;
  final int minor;
  final int patch;

  /// Whether this is [least] or later.
  bool atLeast(ClaudeCodeVersion least) {
    final [a, b] = [
      for (final v in [this, least]) [v.major, v.minor, v.patch],
    ];
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is ClaudeCodeVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
