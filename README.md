# Agent Memory

**Give your AI coding assistant persistent, queryable memory — across sessions, projects, and agents.**

Agent Memory packages [Graphiti](https://github.com/getzep/graphiti) (a temporally-aware knowledge graph) with a battle-tested **memory protocol**, a **handoff skill**, and a **one-command installer** so your AI agent (Cursor, Claude Desktop, Claude Code) actually remembers what it learned yesterday.

- **Local-first.** Neo4j + Graphiti run in Docker on your machine. Your memory stays private.
- **Thin wrapper.** Graphiti itself is a pinned dependency — you get upstream updates without forking.
- **Multi-provider.** Works with OpenAI, Anthropic, Gemini, or Groq (local Ollama is not supported by this Graphiti MCP pin yet).
- **One-command install.** `./install.sh` wires everything into your MCP client automatically.

---

## What it does

Without this, your AI agent forgets everything when the session ends. With it:

- **Search before answering.** Every technical question triggers a graph search first — if you (or a previous session) already solved it, the agent uses that answer.
- **Save after solving.** When the agent figures out something new (a fix, a procedure, a preference), it stores it to the graph immediately.
- **Verify after saving.** Every write is followed by a read-back to confirm it landed.
- **Cross-session handoff.** End a session with `/agent-memory-handoff` and the next agent picks up exactly where you left off — decisions, blockers, next steps, relevant files.

The behavioral protocol is the real value. Graphiti is the storage engine; this project is the *discipline* that makes the storage useful.

---

## Quick start

### Prerequisites

- [Docker](https://docs.docker.com/get-docker/) (or Docker Desktop / OrbStack)
- An LLM provider API key (OpenAI / Anthropic / Gemini / Groq)
- macOS or Linux. Windows users: use WSL2.

### Install

```bash
git clone https://github.com/<your-org>/agent-memory.git
cd agent-memory
./install.sh                # prompts you for LLM provider + key, starts Neo4j, clones+pins Graphiti, wires up your MCP client
```

The installer will ask:
1. Your LLM provider (OpenAI / Anthropic / Gemini / Groq)
2. The matching API key (input hidden)
3. Which MCP client(s) you use (Cursor, Claude Desktop, Claude Code)

…then it does everything else. Restart the client afterward and the memory tools will be available.

> Prefer to configure by hand? `cp .env.example .env`, fill it in, then run `./install.sh` — the prompts are skipped if `.env` already exists.

### Verify

Ask your agent:

> "Search your memory for anything about this project."

If the graph is empty it'll say so — that's correct. The memory grows as you work.

To save a handoff at the end of a session, tell the agent:

> "Save a handoff of this session."

…or invoke `/agent-memory-handoff` directly in Cursor.

---

## Configuration

All config lives in `.env` at the project root. See [`.env.example`](.env.example) for the full list.

| Variable | Purpose | Default |
|---|---|---|
| `LLM_PROVIDER` | `openai` / `anthropic` / `gemini` / `groq` | `openai` |
| `OPENAI_API_KEY` etc. | Provider keys (set the one matching `LLM_PROVIDER`) | — |
| `NEO4J_PASSWORD` | Password for the local Neo4j | `development` |
| `GRAPHITI_GROUP_ID` | The default group agents search/write under | `agent-memory` |
| `GRAPHITI_VERSION` | Pinned Graphiti git ref to clone | see `.env.example` |

### Changing the LLM provider

Supported by this project's pinned Graphiti MCP server today: `openai`, `anthropic`, `gemini`, `groq` (set the matching `*_API_KEY` in `.env`).

**Ollama:** Documented historically, but the pinned Graphiti MCP CLI (`--llm-provider`) does **not** include `ollama`. Choosing it causes the MCP server to default to OpenAI and fail with a missing API key — `scripts/run-mcp.sh` and `install.sh` now reject it early. Track upstream Graphiti MCP for native Ollama, or use a cloud provider key until then.

---

## How the memory protocol works

This is the part you can't get from `getzep/graphiti` alone. Two files define agent behavior:

1. **`rules/graphiti-memory-protocol.mdc`** — a Cursor rule (also usable as a system prompt for Claude) that enforces: *search before answering, save after solving, verify after saving.*
2. **`skills/agent-memory-handoff/SKILL.md`** — defines the JSON handoff schema, the "update-don't-multiply" principle, stable naming, and the retrieve workflow.

The installer copies both into your MCP client's rules/skills directories. If your client doesn't support rules/skills natively (e.g. Claude Desktop), the same content is exposed as `AGENT_PROMPT.md` — paste it into your client's system prompt.

---

## Project layout

```
agent-memory/
├── install.sh                      # one-command installer
├── docker-compose.yml              # Neo4j (+ optional FalkorDB)
├── .env.example                    # all config knobs
├── scripts/
│   ├── run-mcp.sh                  # secret-free launcher (reads .env)
│   ├── start.sh / stop.sh / status.sh
│   └── update-graphiti.sh          # bump the pinned Graphiti version
├── skills/
│   └── agent-memory-handoff/SKILL.md
├── rules/
│   └── graphiti-memory-protocol.mdc
├── mcp-clients/
│   ├── cursor.json                 # drop-in MCP server config
│   └── claude-desktop.json
└── AGENT_PROMPT.md                 # system-prompt fallback for clients w/o rules
```

---

## Uninstall

```bash
./scripts/stop.sh                    # stop Neo4j
docker volume rm agent-memory_neo4j_data   # (optional) wipe the graph
# then remove the MCP server entry from your client's config, and delete the cloned graphiti/ dir
```

---

## License & attribution

Agent Memory is licensed under the Apache 2.0 License (see [LICENSE](LICENSE)).

It depends on [Graphiti](https://github.com/getzep/graphiti) by Zep, Inc., also Apache 2.0. The Graphiti source is cloned as a pinned dependency at install time — it is not bundled in this repo.

---

## Status

Early. The protocol has been used in daily agent work but the packaging is new. Feedback and PRs welcome.
