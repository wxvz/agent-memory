---
name: agent-memory-install-debug
description: >-
  Triages and repairs the Agent Memory bootstrap pipeline (install.sh,
  scripts/start.sh, scripts/run-mcp.sh, docker-compose). Use when install fails,
  MCP client config is wrong, Neo4j won't start, Graphiti clone/pin drifts,
  .env/provider key prompts misbehave, or the user mentions install.sh /
  bootstrap / "agent-memory install". Preflight: flow-inspector when
  editing/running this skill's pipeline.
---

# Agent Memory install debug

Explain and fix bootstrap defects without rewriting the whole installer.

**Artifacts:** `install.sh` → `scripts/start.sh` → Neo4j (`docker-compose.yml`) → MCP patch → `scripts/run-mcp.sh`

## When to use

- `./install.sh` exits mid-flow or "succeeds" but MCP/Neo4j doesn't work
- User asks what a flow-inspector finding means in plain language
- Partial install (`.env` exists, `graphiti/` wrong pin, MCP entry missing)

## Plain-language explain mode

When the user wants findings explained (not patched yet):

1. Map each finding to the table in [findings-map.md](findings-map.md).
2. For every item, say in everyday words:
   - **What breaks** (symptom)
   - **What the fix changes** (which file/step)
   - **What it affects** (who/what on re-run: `.env`, Docker, Cursor MCP, Graphiti clone)
3. Group by severity; lead with Critical.
4. Do **not** implement unless the user asks to fix.

## Repair mode

When the user asks to fix:

1. Run **flow-inspector** first if editing/running the install pipeline (unless they said skip).
2. Prefer smallest patch; keep `set -euo pipefail`.
3. After patch, re-run only the failed step when possible (see Recovery).
4. Do not commit unless asked.

## Checklist (ordered)

```
- [ ] 1. Prereqs: docker (daemon), uv, jq, git
- [ ] 2. .env exists; provider key valid for LLM_PROVIDER
- [ ] 3. graphiti/ matches GRAPHITI_VERSION (or update-graphiti.sh)
- [ ] 4. uv sync in graphiti/mcp_server (errors visible)
- [ ] 5. Neo4j healthy (./scripts/start.sh / status.sh)
- [ ] 6. MCP client entry points at scripts/run-mcp.sh
- [ ] 7. Cursor skill/rule only if client 1 chosen
```

## Recovery (partial installs)

| State | Do |
|-------|----|
| `graphiti/` wrong / failed clone | `rm -rf graphiti` then re-run install, or `./scripts/update-graphiti.sh <ref>` |
| `.env` present, key empty | Re-run `./install.sh` (re-prompts) or edit `.env` by hand |
| Neo4j down | Start Docker Desktop → `./scripts/start.sh` |
| MCP missing / wrong | Re-run install and choose `1`–`3`, or patch per `mcp-clients/` |
| Want skip MCP | Choose `4` alone (not mixed with 1–3) |

## Hard rules

- Never put API keys in MCP JSON; launcher must read `.env`.
- Quote/escape values written into `.env`; assume keys may contain `| $ \` etc.
- Define bash functions **before** the main flow calls them.
- Clone Graphiti with `git clone --depth 1 --branch "$GRAPHITI_VERSION"`.
- Cursor MCP: `command` = launcher path. Avoid `bash -c` with unquoted paths.

