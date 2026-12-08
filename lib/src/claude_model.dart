/// How much the model works on a reply, as Claude Code's `--effort` takes
/// it. Claude Code sends it to the model as `output_config.effort`, and
/// only where the model takes it: it lowers a level the model lacks, and
/// some models ignore it entirely (experiment 43).
enum ClaudeCodeEffort { low, medium, high, xhigh, max }

/// The model Claude Code is asked to use, as `--model` takes it, such as
/// `claude-haiku-4-5`: not empty, no whitespace, and not starting with `-`,
/// so it can never be read as another flag.
final class ClaudeModel {
  const ClaudeModel._(this.value);

  /// [raw] as a model, or null when it breaks the rule.
  static ClaudeModel? parse(String raw) =>
      raw.isEmpty || raw.startsWith('-') || raw.contains(RegExp(r'\s'))
      ? null
      : ClaudeModel._(raw);

  final String value;

  @override
  bool operator ==(Object other) =>
      other is ClaudeModel && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}
