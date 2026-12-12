import 'dart:io';

import 'package:checked_json/checked_json.dart';
import 'package:claude_code_runner/claude_code_runner.dart';

/// `ask_through_runner <claude> <work folder>`: asks the runner the
/// question `sdk_reference_recording`'s SDK script asks, with the same
/// system prompt, model and `read_note` tool, starting `<claude>` (the
/// recording one, through a script that sets its variables). Prints how
/// the run ended. The token is a fake: the recorder swaps it for the
/// stand-in API's key.
Future<void> main(List<String> args) async {
  final ended = await runConversation(
    ClaudeCodeSetup(
      signIn: ClaudeCodeSetupToken.parse('x' * 108)!,
      model: ClaudeModel.parse('claude-haiku-5-5')!,
      systemPrompt: 'You are an agent. Use the tools. Never guess.',
      tools: [
        OfferedTool(
          name: ToolName.of('read_note'),
          description: 'Read the note with this name.',
          inputSchema: JsonObject.of({
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
            },
            'required': ['name'],
          }),
        ),
      ],
    ),
    ClaudeCodeLauncher(
      flags: ClaudeCodeFlags.everyFlag,
      workingFolder: Directory(args[1]),
      executable: args[0],
      log: stderr.writeln,
    ),
    planted: const [],
    question: UserMessage.text('Read note A and tell me what it says.'),
    deadline: const Duration(minutes: 2),
  );
  stdout.writeln(ended.result);
}
