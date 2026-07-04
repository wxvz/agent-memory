# Manual MCP client setup

If you ran `./install.sh` and selected your client, you don't need this file. It's for users who prefer to wire things up manually, or who use a client the installer doesn't auto-patch yet.

## The launcher

Every client config points at the same launcher script:

```
<project-root>/scripts/run-mcp.sh
```

That script reads `.env` from the project root and execs the Graphiti MCP server. Use its **absolute path** in your config.

## Cursor

Cursor reads MCP config from `~/.cursor/mcp.json`. Add:

```json
{
  "mcpServers": {
    "agent-memory": {
      "command": "/absolute/path/to/agent-memory/scripts/run-mcp.sh",
      "args": []
    }
  }
}
```

Cursor also supports native rules and skills — copy these in for the full experience:

```bash
cp -r skills/agent-memory-handoff ~/.cursor/skills/
cp rules/graphiti-memory-protocol.mdc ~/.cursor/rules/
```

## Claude Desktop

Config path:
- macOS: `~/Library/Application Support/Claude/claude_desktop_config.json`
- Linux: `~/.config/Claude/claude_desktop_config.json`

```json
{
  "mcpServers": {
    "agent-memory": {
      "command": "bash",
      "args": ["-c", "/absolute/path/to/agent-memory/scripts/run-mcp.sh"]
    }
  }
}
```

Claude Desktop has no rules/skills concept — paste `AGENT_PROMPT.md` into your project/system prompt to get the memory protocol behavior.

## Claude Code

Config path: `~/.claude.json`. Same shape as Claude Desktop above.

## Other MCP clients

Any MCP-compatible client works. Just point it at the launcher script via whatever command/args mechanism the client expects. If your client speaks HTTP instead of stdio, set `MCP_TRANSPORT=http` (and optionally `MCP_HTTP_PORT`) in `.env`, run `./scripts/start.sh`, and point your client at `http://localhost:8000/mcp/`.
