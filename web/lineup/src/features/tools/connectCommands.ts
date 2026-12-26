/**
 * The line that connects each coding agent to Lineup's MCP server (docs/mcp.md), as its own CLI
 * takes it. Codex takes no header: it reads the token from a variable each time it starts.
 */

export interface ConnectCommand {
  agent: string;
  command: string;
  /** What must be set wherever the agent runs, before the command. */
  variable?: string;
}

export function connectCommands(endpoint: string, secret: string): ConnectCommand[] {
  const bearer = `Bearer ${secret}`;
  return [
    { agent: 'claude', command: `claude mcp add --transport http lineup ${endpoint} --header "Authorization: ${bearer}"` },
    { agent: 'codex', command: `codex mcp add lineup --url ${endpoint} --bearer-token-env-var LINEUP_TOKEN`, variable: `LINEUP_TOKEN=${secret}` },
    { agent: 'gemini', command: `gemini mcp add --scope user --transport http --header "Authorization: ${bearer}" lineup ${endpoint}` },
    { agent: 'opencode', command: `opencode mcp add lineup --url ${endpoint} --header "Authorization=${bearer}"` },
    { agent: 'copilot', command: `copilot mcp add --transport http --header "Authorization: ${bearer}" lineup ${endpoint}` },
  ];
}
