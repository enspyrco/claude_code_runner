import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:is_model_vocabulary/is_model_vocabulary.dart';

/// The name of the MCP server through which the caller's tools are offered.
/// The model sees each tool as `mcp__tools__<name>`.
const toolServer = 'tools';

/// What Claude Code puts before an offered tool's name.
const offeredPrefix = 'mcp__${toolServer}__';

/// The longest name a tool can be offered under: the Messages API takes
/// 64 characters, [offeredPrefix] included.
const longestToolName = 64 - offeredPrefix.length;

/// [name] as the model is offered it and calls it.
String offeredName(String name) => '$offeredPrefix$name';

/// Who says a message to Claude Code.
enum MessageRole { user, assistant }

/// One message as Claude Code's stdin carries it: who says it, and its
/// content blocks as the Messages API spells them.
typedef ClaudeMessage = ({MessageRole role, List<Object?> content});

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
