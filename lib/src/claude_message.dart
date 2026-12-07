import 'dart:convert';

import 'package:checked_json/checked_json.dart';

/// The name of the MCP server through which the caller's tools are offered.
/// The model sees each tool as `mcp__tools__<name>`.
const toolServer = 'tools';

/// What Claude Code puts before an offered tool's name.
const offeredPrefix = 'mcp__${toolServer}__';

/// The longest name a tool can be offered under: the Messages API takes
/// 64 characters, [offeredPrefix] included.
const longestToolName = 64 - offeredPrefix.length;

/// The name a tool is offered under: 1 to [longestToolName] of `a-z`,
/// `A-Z`, `0-9`, `_` and `-`, so that with [offeredPrefix] it keeps the
/// Messages API's rule.
final class ToolName {
  const ToolName._(this.value);

  /// [name], written in code, as a tool name; one that breaks the rule is
  /// an [ArgumentError] naming it.
  factory ToolName.of(String name) =>
      parse(name) ??
      (throw ArgumentError.value(
        name,
        'name',
        'not 1 to $longestToolName of a-zA-Z0-9_-',
      ));

  /// [raw] as a tool name, or null when it breaks the rule.
  static ToolName? parse(String raw) =>
      _rule.hasMatch(raw) ? ToolName._(raw) : null;

  /// The tool [offered] names, as the model calls it, or null when it is
  /// not the name of a tool offered through [toolServer].
  static ToolName? parseOffered(String offered) =>
      offered.startsWith(offeredPrefix)
      ? parse(offered.substring(offeredPrefix.length))
      : null;

  static final _rule = RegExp('^[a-zA-Z0-9_-]{1,$longestToolName}\$');

  final String value;

  /// The name as the model is offered it and calls it.
  String get offered => '$offeredPrefix$value';

  @override
  bool operator ==(Object other) => other is ToolName && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// A tool as the model is shown it: its [name], what it is for, and the
/// JSON Schema its input must match.
final class OfferedTool {
  const OfferedTool({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final ToolName name;
  final String description;
  final JsonObject inputSchema;

  /// The tool as the runner's MCP server lists it.
  JsonObject toJson() => JsonObject.of({
    'name': name.value,
    'description': description,
    'inputSchema': inputSchema.asUncheckedMap(),
  });

  @override
  bool operator ==(Object other) =>
      other is OfferedTool &&
      other.name == name &&
      other.description == description &&
      other.inputSchema == inputSchema;

  @override
  int get hashCode => Object.hash(name, description, inputSchema);
}

/// The id the model gives one tool call (`toolu_…`), echoed back with its
/// result and compared byte for byte. Loose on purpose, since it is only
/// ever echoed: 1 to 1,024 characters with no control characters.
final class ToolCallId {
  const ToolCallId._(this.value);

  /// [raw] as a call id, or null when it is empty, too long, or carries a
  /// control character.
  static ToolCallId? parse(String raw) =>
      raw.isNotEmpty && raw.length <= 1024 && !raw.contains(_control)
      ? ToolCallId._(raw)
      : null;

  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  final String value;

  @override
  bool operator ==(Object other) => other is ToolCallId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// A block a user message can hold.
sealed class UserBlock {
  Object? get _wire;
}

/// A block an assistant message can hold.
sealed class AssistantBlock {
  Object? get _wire;
}

/// Text, from either side.
final class TextBlock implements UserBlock, AssistantBlock {
  const TextBlock(this.text);

  final String text;

  @override
  Object? get _wire => {'type': 'text', 'text': text};

  @override
  bool operator ==(Object other) => other is TextBlock && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// A call the model made to an offered tool, as a real `tool_use` block, so
/// no text can pass for one.
final class ToolUseBlock implements AssistantBlock {
  const ToolUseBlock({
    required this.id,
    required this.name,
    required this.input,
  });

  final ToolCallId id;
  final ToolName name;
  final JsonObject input;

  @override
  Object? get _wire => {
    'type': 'tool_use',
    'id': id.value,
    'name': name.offered,
    'input': input.asUncheckedMap(),
  };

  @override
  bool operator ==(Object other) =>
      other is ToolUseBlock &&
      other.id == id &&
      other.name == name &&
      other.input == input;

  @override
  int get hashCode => Object.hash(id, name, input);
}

/// The result of the call [toolUseId], as a real `tool_result` block.
final class ToolResultBlock implements UserBlock {
  const ToolResultBlock({
    required this.toolUseId,
    required this.text,
    this.isError = false,
  });

  final ToolCallId toolUseId;
  final String text;
  final bool isError;

  @override
  Object? get _wire => {
    'type': 'tool_result',
    'tool_use_id': toolUseId.value,
    'content': [
      {'type': 'text', 'text': text},
    ],
    if (isError) 'is_error': true,
  };

  @override
  bool operator ==(Object other) =>
      other is ToolResultBlock &&
      other.toolUseId == toolUseId &&
      other.text == text &&
      other.isError == isError;

  @override
  int get hashCode => Object.hash(toolUseId, text, isError);
}

/// Who says a message to Claude Code.
enum MessageRole { user, assistant }

/// One message as Claude Code's stdin carries it: who says it, and its
/// blocks. Equal when its side and blocks are.
sealed class ClaudeMessage {
  const ClaudeMessage();

  MessageRole get role;

  /// Its blocks as the Messages API spells them.
  List<Object?> get content;
}

/// What the person, or the tools' results, say.
final class UserMessage extends ClaudeMessage {
  /// [blocks], at least one; none is an [ArgumentError].
  UserMessage(List<UserBlock> blocks) : blocks = _blocks(blocks);

  /// One block of [text].
  UserMessage.text(String text) : blocks = List.unmodifiable([TextBlock(text)]);

  final List<UserBlock> blocks;

  @override
  MessageRole get role => MessageRole.user;

  @override
  List<Object?> get content => [for (final block in blocks) block._wire];

  @override
  bool operator ==(Object other) =>
      other is UserMessage && _sameBlocks(other.blocks, blocks);

  @override
  int get hashCode => Object.hash(role, Object.hashAll(blocks));
}

/// What the model said, or is planted as having said.
final class AssistantMessage extends ClaudeMessage {
  /// [blocks], at least one; none is an [ArgumentError].
  AssistantMessage(List<AssistantBlock> blocks) : blocks = _blocks(blocks);

  /// One block of [text].
  AssistantMessage.text(String text)
    : blocks = List.unmodifiable([TextBlock(text)]);

  final List<AssistantBlock> blocks;

  @override
  MessageRole get role => MessageRole.assistant;

  @override
  List<Object?> get content => [for (final block in blocks) block._wire];

  @override
  bool operator ==(Object other) =>
      other is AssistantMessage && _sameBlocks(other.blocks, blocks);

  @override
  int get hashCode => Object.hash(role, Object.hashAll(blocks));
}

List<B> _blocks<B>(List<B> blocks) => blocks.isEmpty
    ? throw ArgumentError.value(blocks, 'blocks', 'no blocks')
    : List.unmodifiable(blocks);

bool _sameBlocks(List<Object> a, List<Object> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The one line written to Claude Code's stdin for [message], the [index]th
/// of its conversation. A user message that is not [last] is only appended:
/// `shouldQuery: false` asks no model turn of it, and Claude Code
/// acknowledges it with a result that used no model. An assistant message
/// is appended at once and acknowledged by nothing. [last] is the message
/// the model answers.
///
/// An assistant message carries an id of its own, from its place in the
/// conversation: Claude Code joins assistant messages that share an id,
/// and 2.1.112 reads two with none as sharing one, joining two turns into
/// one.
String stdinLine(
  ClaudeMessage message, {
  required int index,
  required bool last,
}) =>
    '${jsonEncode({
      'type': message.role.name,
      if (message.role == MessageRole.user && !last) 'shouldQuery': false,
      'message': {if (message.role == MessageRole.assistant) 'id': 'msg_turn_$index', 'role': message.role.name, 'content': message.content},
    })}\n';
