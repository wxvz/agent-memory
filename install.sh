#!/usr/bin/env bash
# install.sh — one-command installer for Agent Memory.
#
# What it does:
#   1. Checks prerequisites (docker, uv, jq)
#   2. Ensures .env exists (copies from .env.example if missing)
#   3. Clones Graphiti at the pinned version into ./graphiti/
#   4. Starts Neo4j via docker compose
#   5. Asks which MCP client(s) you use and patches their config
#   6. Copies the skill + rule into Cursor's dirs (if Cursor is chosen)
#
# Safe to re-run. Will not overwrite an existing .env.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

color() { printf '\033[%sm%s\033[0m' "$1" "$2"; }
info()  { echo "$(color '1;34' '→') $*"; }
ok()    { echo "$(color '1;32' '✓') $*"; }
warn()  { echo "$(color '1;33' '!') $*" >&2; }
die()   { echo "$(color '1;31' '✗') $*" >&2; exit 1; }

# ── 1. Prerequisites ──────────────────────────────────────────────
info "Checking prerequisites..."
command -v docker >/dev/null  || die "docker not found. Install: https://docs.docker.com/get-docker/"
command -v uv >/dev/null      || die "uv not found. Install: curl -LsSf https://astral.sh/uv/install.sh | sh"
command -v jq >/dev/null      || die "jq not found. Install via your package manager (brew install jq / apt install jq)"
command -v git >/dev/null     || die "git not found."
ok "Prerequisites present."

# ── 2. .env ───────────────────────────────────────────────────────
if [[ ! -f .env ]]; then
  info "No .env found — copying from .env.example."
  cp .env.example .env
  prompt_provider_and_key   # writes LLM_PROVIDER + provider key into .env
fi

# Re-source .env so downstream steps see the values
set -a; source .env; set +a

# Sanity-check that a provider key is set
LLM_PROVIDER="${LLM_PROVIDER:-openai}"
case "$LLM_PROVIDER" in
  openai)    [[ -n "${OPENAI_API_KEY:-}" ]]    || die "LLM_PROVIDER=openai but OPENAI_API_KEY is empty in .env" ;;
  anthropic) [[ -n "${ANTHROPIC_API_KEY:-}" ]] || die "LLM_PROVIDER=anthropic but ANTHROPIC_API_KEY is empty in .env" ;;
  gemini)    [[ -n "${GEMINI_API_KEY:-}" ]]    || die "LLM_PROVIDER=gemini but GEMINI_API_KEY is empty in .env" ;;
  groq)      [[ -n "${GROQ_API_KEY:-}" ]]      || die "LLM_PROVIDER=groq but GROQ_API_KEY is empty in .env" ;;
  ollama)    ok "Using local Ollama (no API key needed)." ;;
  *) die "Unknown LLM_PROVIDER='$LLM_PROVIDER' in .env" ;;
esac
ok ".env looks good (provider=$LLM_PROVIDER)."

# ── 3. Clone Graphiti at pinned version ───────────────────────────
GRAPHITI_VERSION="${GRAPHITI_VERSION:-v0.29.0}"
if [[ ! -d graphiti/.git ]]; then
  info "Cloning Graphiti (this happens once)..."
  git clone --depth 1 https://github.com/getzep/graphiti.git graphiti
  cd graphiti
  git fetch --depth 1 origin "$GRAPHITI_VERSION"
  git checkout "$GRAPHITI_VERSION"
  cd "$SCRIPT_DIR"
  ok "Graphiti cloned at $GRAPHITI_VERSION."
else
  info "Graphiti already cloned. (To update: ./scripts/update-graphiti.sh <ref>)"
fi

# Install Graphiti MCP deps
info "Installing Graphiti MCP server dependencies (uv sync)..."
( cd graphiti/mcp_server && uv sync ) >/dev/null
ok "Graphiti deps installed."

# ── 4. Make scripts executable ────────────────────────────────────
chmod +x scripts/*.sh
ok "Scripts are executable."

# ── 5. Start Neo4j ────────────────────────────────────────────────
info "Starting Neo4j..."
./scripts/start.sh
ok "Neo4j is up."

# ── 6. Patch MCP client configs ───────────────────────────────────
LAUNCHER="$SCRIPT_DIR/scripts/run-mcp.sh"
echo ""
echo "Which MCP client(s) do you use? (space-separated numbers)"
echo "  1) Cursor"
echo "  2) Claude Desktop"
echo "  3) Claude Code"
echo "  4) Skip MCP config (I'll wire it up manually)"
read -rp "> " choices

for c in $choices; do
  case "$c" in
    1) install_cursor "$LAUNCHER" ;;
    2) install_claude_desktop "$LAUNCHER" ;;
    3) install_claude_code "$LAUNCHER" ;;
    4) warn "Skipping MCP client config. See mcp-clients/ for snippets." ;;
    *) warn "Unknown choice '$c', skipping." ;;
  esac
done

# ── 7. Copy skill + rule into Cursor ──────────────────────────────
# (Cursor is the only client here with native rules/skills support.)
for c in $choices; do
  if [[ "$c" == "1" ]]; then
    CURSOR_SKILLS_DIR="$HOME/.cursor/skills"
    CURSOR_RULES_DIR="$HOME/.cursor/rules"
    info "Installing skill + rule into Cursor..."
    mkdir -p "$CURSOR_SKILLS_DIR" "$CURSOR_RULES_DIR"
    cp -r skills/agent-memory-handoff "$CURSOR_SKILLS_DIR/"
    cp rules/graphiti-memory-protocol.mdc "$CURSOR_RULES_DIR/"
    ok "Cursor skill + rule installed."
    break
  fi
done

echo ""
ok "Done. Restart your MCP client, then ask your agent:"
echo "      \"Search your memory for anything about this project.\""
echo ""
echo "  To save a session handoff:   /agent-memory-handoff"
echo "  To check status:             ./scripts/status.sh"
echo "  To stop Neo4j:               ./scripts/stop.sh"
# ──────────────────────────────────────────────────────────────────
# Per-client installers
# ──────────────────────────────────────────────────────────────────

# Prompts the user for LLM provider + API key and writes them into .env.
# Idempotent: uses sed to update existing lines, appends if missing.
# Keys are read with input suppressed (no echo) to avoid shoulder-surfing.
prompt_provider_and_key() {
  echo ""
  echo "Which LLM provider should Graphiti use?"
  echo "  1) OpenAI"
  echo "  2) Anthropic"
  echo "  3) Gemini"
  echo "  4) Groq"
  echo "  5) Ollama (local, no API key needed)"
  local choice
  while true; do
    read -rp "> [1] " choice
    choice="${choice:-1}"
    case "$choice" in
      1|2|3|4|5) break ;;
      *) warn "Please enter a number 1-5." ;;
    esac
  done

  case "$choice" in
    1) set_env_var "LLM_PROVIDER" "openai" ;;
    2) set_env_var "LLM_PROVIDER" "anthropic" ;;
    3) set_env_var "LLM_PROVIDER" "gemini" ;;
    4) set_env_var "LLM_PROVIDER" "groq" ;;
    5) set_env_var "LLM_PROVIDER" "ollama"; return 0 ;;  # no key needed
  esac

  # Ask for the matching key
  local key
  case "$choice" in
    1) read -rsp "OpenAI API key (sk-...): "    key; echo ;;
    2) read -rsp "Anthropic API key (sk-ant-...): " key; echo ;;
    3) read -rsp "Gemini API key: "               key; echo ;;
    4) read -rsp "Groq API key: "                 key; echo ;;
  esac

  if [[ -z "$key" ]]; then
    die "No key entered. Re-run ./install.sh when you have one ready."
  fi

  case "$choice" in
    1) set_env_var "OPENAI_API_KEY"    "$key" ;;
    2) set_env_var "ANTHROPIC_API_KEY" "$key" ;;
    3) set_env_var "GEMINI_API_KEY"    "$key" ;;
    4) set_env_var "GROQ_API_KEY"      "$key" ;;
  esac

  echo ""   # blank line before the next installer step
}

# set_env_var NAME VALUE — writes/updates a KEY=VALUE line in .env.
# Trims leading/trailing whitespace from VALUE. Uses `command mv` to
# bypass any shell alias (e.g. mv -i) that would prompt on overwrite.
set_env_var() {
  local name="$1" value="$2"
  # Strip accidental surrounding whitespace
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  local tmp; tmp="$(mktemp)"
  if grep -q "^${name}=" .env; then
    sed -E "s|^${name}=.*|${name}=${value}|" .env > "$tmp"
  else
    { cat .env; echo "${name}=${value}"; } > "$tmp"
  fi
  command mv -f "$tmp" .env
}

install_cursor() {
  local launcher="$1"
  local cfg_file="$HOME/.cursor/mcp.json"
  mkdir -p "$(dirname "$cfg_file")"
  [[ -f "$cfg_file" ]] || echo '{"mcpServers":{}}' > "$cfg_file"

  if jq -e --arg n agent-memory '.mcpServers["agent-memory"]' "$cfg_file" >/dev/null 2>&1; then
    info "Cursor already has an 'agent-memory' entry — updating it."
  fi

  local tmp; tmp="$(mktemp)"
  jq --arg launcher "$launcher" \
     '.mcpServers["agent-memory"] = {"command":$launcher,"args":[]}' \
     "$cfg_file" > "$tmp" && mv "$tmp" "$cfg_file"
  ok "Cursor MCP config updated: $cfg_file"
}

install_claude_desktop() {
  local launcher="$1"
  local cfg_file
  if [[ "$OSTYPE" == "darwin"* ]]; then
    cfg_file="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
  else
    cfg_file="$HOME/.config/Claude/claude_desktop_config.json"
  fi
  mkdir -p "$(dirname "$cfg_file")"
  [[ -f "$cfg_file" ]] || echo '{"mcpServers":{}}' > "$cfg_file"

  local tmp; tmp="$(mktemp)"
  jq --arg launcher "$launcher" \
     '.mcpServers["agent-memory"] = {"command":"bash","args":["-c",$launcher]}' \
     "$cfg_file" > "$tmp" && mv "$tmp" "$cfg_file"
  ok "Claude Desktop MCP config updated: $cfg_file"
}

install_claude_code() {
  # Claude Code reads MCP servers from ~/.claude.json
  local launcher="$1"
  local cfg_file="$HOME/.claude.json"
  [[ -f "$cfg_file" ]] || echo '{"mcpServers":{}}' > "$cfg_file"

  local tmp; tmp="$(mktemp)"
  jq --arg launcher "$launcher" \
     '.mcpServers["agent-memory"] = {"command":"bash","args":["-c",$launcher]}' \
     "$cfg_file" > "$tmp" && mv "$tmp" "$cfg_file"
  ok "Claude Code MCP config updated: $cfg_file"
}
