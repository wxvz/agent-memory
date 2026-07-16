#!/usr/bin/env bash
# run-mcp.sh — secret-free launcher for the Graphiti MCP server.
#
# Reads configuration from .env in the project root, exports the
# variables Graphiti expects, and execs the upstream main.py.
#
# This script is referenced by the MCP client configs that install.sh
# writes — so the client just calls this one path and everything works.
set -euo pipefail

# ── Locate project root (directory containing this script's parent) ──
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
GRAPHITI_DIR="$PROJECT_ROOT/graphiti"
MCP_SERVER_DIR="$GRAPHITI_DIR/mcp_server"

# ── Load .env (required — do not fall back to silent defaults) ────
if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$PROJECT_ROOT/.env"
  set +a
else
  echo "ERROR: .env not found at $PROJECT_ROOT/.env" >&2
  echo "       Refusing to launch with default Neo4j credentials (may disagree with Compose)." >&2
  echo "       Run $PROJECT_ROOT/install.sh or: cp $PROJECT_ROOT/.env.example $PROJECT_ROOT/.env" >&2
  exit 1
fi

# ── Required checks ───────────────────────────────────────────────
if [[ ! -d "$MCP_SERVER_DIR" ]]; then
  echo "ERROR: Graphiti is not installed at $GRAPHITI_DIR." >&2
  echo "       Run $PROJECT_ROOT/install.sh first." >&2
  exit 1
fi

if ! command -v uv >/dev/null 2>&1; then
  echo "ERROR: 'uv' is required but not found on PATH." >&2
  echo "       Install it:  curl -LsSf https://astral.sh/uv/install.sh | sh" >&2
  exit 1
fi

# ── Validate provider config ──────────────────────────────────────
LLM_PROVIDER="${LLM_PROVIDER:-openai}"
case "$LLM_PROVIDER" in
  openai)    [[ -n "${OPENAI_API_KEY:-}" ]]    || { echo "ERROR: OPENAI_API_KEY not set in .env" >&2; exit 1; } ;;
  anthropic) [[ -n "${ANTHROPIC_API_KEY:-}" ]] || { echo "ERROR: ANTHROPIC_API_KEY not set in .env" >&2; exit 1; } ;;
  gemini)    [[ -n "${GEMINI_API_KEY:-}" ]]    || { echo "ERROR: GEMINI_API_KEY not set in .env" >&2; exit 1; } ;;
  groq)      [[ -n "${GROQ_API_KEY:-}" ]]      || { echo "ERROR: GROQ_API_KEY not set in .env" >&2; exit 1; } ;;
  ollama)
    # Graphiti MCP at GRAPHITI_VERSION (see .env) exposes --llm-provider
    # openai|azure_openai|anthropic|gemini|groq only — not ollama. Without this
    # guard the server silently defaults to OpenAI and fails with a missing key.
    echo "ERROR: LLM_PROVIDER=ollama is not supported by this Graphiti MCP pin." >&2
    echo "       Set LLM_PROVIDER to openai, anthropic, gemini, or groq (and the matching API key)." >&2
    echo "       See README 'Changing the LLM provider' for details." >&2
    exit 1
    ;;
  *) echo "ERROR: unknown LLM_PROVIDER='$LLM_PROVIDER'" >&2; exit 1 ;;
esac

# ── Export what Graphiti expects ──────────────────────────────────
export NEO4J_URI="${NEO4J_URI:-bolt://localhost:${NEO4J_PORT:-7687}}"
export NEO4J_USER="${NEO4J_USER:-neo4j}"
export NEO4J_PASSWORD="${NEO4J_PASSWORD:-development}"

# Provider keys are exported unconditionally; Graphiti reads whichever
# matches its configured provider.
export OPENAI_API_KEY="${OPENAI_API_KEY:-}"
export ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}"
export GEMINI_API_KEY="${GEMINI_API_KEY:-}"
export GROQ_API_KEY="${GROQ_API_KEY:-}"

# Optional knobs — only exported if set, so Graphiti's own defaults apply.
[[ -n "${SEMAPHORE_LIMIT:-}" ]]              && export SEMAPHORE_LIMIT
[[ -n "${MAX_REFLEXION_ITERATIONS:-}" ]]     && export MAX_REFLEXION_ITERATIONS

GROUP_ID="${GRAPHITI_GROUP_ID:-agent-memory}"
TRANSPORT="${MCP_TRANSPORT:-stdio}"

# ── Launch ────────────────────────────────────────────────────────
cd "$MCP_SERVER_DIR"

if [[ "$TRANSPORT" == "stdio" ]]; then
  exec uv run main.py \
    --database-provider neo4j \
    --group-id "$GROUP_ID" \
    --transport stdio
elif [[ "$TRANSPORT" == "http" ]]; then
  export PORT="${MCP_HTTP_PORT:-8000}"
  exec uv run main.py \
    --database-provider neo4j \
    --group-id "$GROUP_ID" \
    --transport http
else
  echo "ERROR: MCP_TRANSPORT must be 'stdio' or 'http' (got: $TRANSPORT)" >&2
  exit 1
fi
