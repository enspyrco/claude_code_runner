// node ask.mjs <claude> <work folder> <scratch folder>: asks the Agent SDK
// the question ask_through_runner asks the runner, with the same system
// prompt, model and read_note tool, starting <claude> (the recording one).
// Everything else is the SDK's default. No built-in tools, so the two
// offer the model the same thing; every tool use is allowed. Prints each
// message the SDK yields.
import { createSdkMcpServer, query, tool } from '@anthropic-ai/claude-agent-sdk';
import { z } from 'zod';

const [claude, work, scratch] = process.argv.slice(2);

const readNote = tool(
  'read_note',
  'Read the note with this name.',
  { name: z.string() },
  async ({ name }) => ({ content: [{ type: 'text', text: `Note ${name}: hello.` }] }),
);

for await (const message of query({
  prompt: 'Read note A and tell me what it says.',
  options: {
    pathToClaudeCodeExecutable: claude,
    cwd: work,
    env: {
      PATH: process.env.PATH,
      HOME: `${scratch}/home`,
      CLAUDE_CONFIG_DIR: `${scratch}/config`,
    },
    model: 'claude-haiku-5-5',
    systemPrompt: 'You are an agent. Use the tools. Never guess.',
    tools: [],
    mcpServers: { tools: createSdkMcpServer({ name: 'tools', tools: [readNote] }) },
    canUseTool: async (_name, input) => ({ behavior: 'allow', updatedInput: input }),
    stderr: (text) => process.stderr.write(text),
  },
})) {
  console.log(JSON.stringify({ type: message.type, subtype: message.subtype }));
}
