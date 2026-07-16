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

# ──────────────────────────────────────────────────────────────────
# Helpers (must be defined before the main flow calls them)
# ──────────────────────────────────────────────────────────────────

# Prompts the user for LLM provider + API key and writes them into .env.
# Keys are read with input suppressed (no echo) to avoid shoulder-surfing.
prompt_provider_and_key() {
  echo ""
  echo "Which LLM provider should Graphiti use?"
  echo "  1) OpenAI"
  echo "  2) Anthropic"
  echo "  3) Gemini"
  echo "  4) Groq"
  local choice
  while true; do
    read -rp "> [1] " choice
    choice="${choice:-1}"
    case "$choice" in
      1|2|3|4) break ;;
      5) warn "Ollama is not supported by this Graphiti MCP pin yet. Pick 1–4." ;;
      *) warn "Please enter a number 1-4." ;;
    esac
  done

  case "$choice" in
    1) set_env_var "LLM_PROVIDER" "openai" ;;
    2) set_env_var "LLM_PROVIDER" "anthropic" ;;
    3) set_env_var "LLM_PROVIDER" "gemini" ;;
    4) set_env_var "LLM_PROVIDER" "groq" ;;
  esac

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

  echo ""
}

# set_env_var NAME VALUE — writes/updates KEY="VALUE" in .env.
# Double-quoted + escapes so values work for both `source` and Docker Compose.
set_env_var() {
  local name="$1" value="$2"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    die "Refusing to write newline characters into $name"
  fi

  # Neo4j Docker AUTH is neo4j/${NEO4J_PASSWORD}; '/' in the password breaks parsing.
  if [[ "$name" == "NEO4J_PASSWORD" && "$value" == */* ]]; then
    warn "Neo4j Docker AUTH uses '/' as the user/password delimiter."
    die "Choose a NEO4J_PASSWORD without '/' and re-run ./install.sh (or edit .env)."
  fi

  # Escape for double-quoted .env values: \, ", $, `
  local escaped="$value"
  escaped="${escaped//\\/\\\\}"
  escaped="${escaped//\"/\\\"}"
  escaped="${escaped//\$/\\\$}"
  escaped="${escaped//\`/\\\`}"
  local line_out="${name}=\"${escaped}\""

  # Characters that remain awkward for some .env / Compose parsers even when quoted.
  if [[ "$value" == *['#']* || "$value" == *"'"* || "$value" =~ [[:cntrl:]] ]]; then
    warn "$name value contains characters that may still confuse some .env parsers; verify .env if services misbehave."
  fi

  local tmp; tmp="$(mktemp)"
  local found=0
  if [[ -f .env ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "${name}="* ]]; then
        printf '%s\n' "$line_out" >> "$tmp"
        found=1
      else
        printf '%s\n' "$line" >> "$tmp"
      fi
    done < .env
  fi
  if [[ "$found" -eq 0 ]]; then
    printf '%s\n' "$line_out" >> "$tmp"
  fi
  command mv -f "$tmp" .env
}

# True if the active provider has a usable key (or needs none).
provider_key_ok() {
  case "${LLM_PROVIDER:-openai}" in
    openai)    [[ -n "${OPENAI_API_KEY:-}" ]] ;;
    anthropic) [[ -n "${ANTHROPIC_API_KEY:-}" ]] ;;
    gemini)    [[ -n "${GEMINI_API_KEY:-}" ]] ;;
    groq)      [[ -n "${GROQ_API_KEY:-}" ]] ;;
    ollama)
      # Not supported by this Graphiti MCP pin — treat as missing so install re-prompts.
      return 1
      ;;
    *) return 1 ;;
  esac
}

# Write or update mcpServers["agent-memory"]. Skips customized entries;
# backs up before overwrite.
# Returns: 0 = wrote, 2 = skipped (left unchanged).
write_agent_memory_mcp() {
  local cfg_file="$1" launcher="$2"
  mkdir -p "$(dirname "$cfg_file")"
  [[ -f "$cfg_file" ]] || echo '{"mcpServers":{}}' > "$cfg_file"

  if ! jq -e '.mcpServers | type == "object"' "$cfg_file" >/dev/null 2>&1; then
    die "MCP config is not valid JSON (expected .mcpServers object): $cfg_file"
  fi

  if jq -e '.mcpServers["agent-memory"]' "$cfg_file" >/dev/null 2>&1; then
    local existing_cmd
    existing_cmd="$(jq -r '.mcpServers["agent-memory"].command // empty' "$cfg_file")"
    # Keep true customizations. Migrate our older `bash -c` shape and
    # refresh when command already points at this launcher.
    if [[ -n "$existing_cmd" && "$existing_cmd" != "$launcher" && "$existing_cmd" != "bash" ]]; then
      warn "Existing 'agent-memory' MCP entry uses command='$existing_cmd' — leaving $cfg_file unchanged."
      return 2
    fi
    # Only migrate bash when args are ["-c", "<path>"] and path is our launcher
    # (exact match) or ends with /scripts/run-mcp.sh.
    if [[ "$existing_cmd" == "bash" ]]; then
      local arg_count arg0 arg1
      arg_count="$(jq -r '.mcpServers["agent-memory"].args | length // 0' "$cfg_file")"
      arg0="$(jq -r '.mcpServers["agent-memory"].args[0] // empty' "$cfg_file")"
      arg1="$(jq -r '.mcpServers["agent-memory"].args[1] // empty' "$cfg_file")"
      if [[ "$arg_count" != "2" || "$arg0" != "-c" ]]; then
        warn "Existing 'agent-memory' MCP entry uses bash with unexpected args — leaving $cfg_file unchanged."
        return 2
      fi
      if [[ "$arg1" != "$launcher" && "$arg1" != */scripts/run-mcp.sh ]]; then
        warn "Existing 'agent-memory' MCP entry uses bash -c with unrecognized path '$arg1' — leaving $cfg_file unchanged."
        return 2
      fi
    fi
    # Refreshing launcher entry drops any extra keys (env, etc.).
    if [[ "$existing_cmd" == "$launcher" ]]; then
      local extra_keys
      extra_keys="$(jq -r '.mcpServers["agent-memory"] | keys[] | select(. != "command" and . != "args")' "$cfg_file")"
      if [[ -n "$extra_keys" ]]; then
        warn "Existing 'agent-memory' MCP entry has extra fields that will be dropped on overwrite:"
        while IFS= read -r k; do
          [[ -n "$k" ]] && warn "  - $k"
        done <<< "$extra_keys"
      fi
    fi
    cp "$cfg_file" "${cfg_file}.bak.agent-memory"
    info "Backed up MCP config → ${cfg_file}.bak.agent-memory"
  fi

  local tmp; tmp="$(mktemp)"
  jq --arg launcher "$launcher" \
     '.mcpServers["agent-memory"] = {"command":$launcher,"args":[]}' \
     "$cfg_file" > "$tmp" && mv "$tmp" "$cfg_file"
  return 0
}

install_cursor() {
  local launcher="$1"
  local cfg_file="$HOME/.cursor/mcp.json"
  local rc=0
  write_agent_memory_mcp "$cfg_file" "$launcher" || rc=$?
  case "$rc" in
    0) ok "Cursor MCP config updated: $cfg_file" ;;
    2) warn "Cursor MCP config left unchanged: $cfg_file" ;;
    *) return "$rc" ;;
  esac
}

install_claude_desktop() {
  local launcher="$1"
  local cfg_file
  if [[ "$OSTYPE" == "darwin"* ]]; then
    cfg_file="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
  else
    cfg_file="$HOME/.config/Claude/claude_desktop_config.json"
  fi
  local rc=0
  write_agent_memory_mcp "$cfg_file" "$launcher" || rc=$?
  case "$rc" in
    0) ok "Claude Desktop MCP config updated: $cfg_file" ;;
    2) warn "Claude Desktop MCP config left unchanged: $cfg_file" ;;
    *) return "$rc" ;;
  esac
}

install_claude_code() {
  local launcher="$1"
  local cfg_file="$HOME/.claude.json"
  local rc=0
  write_agent_memory_mcp "$cfg_file" "$launcher" || rc=$?
  case "$rc" in
    0) ok "Claude Code MCP config updated: $cfg_file" ;;
    2) warn "Claude Code MCP config left unchanged: $cfg_file" ;;
    *) return "$rc" ;;
  esac
}

graphiti_matches_pin() {
  local pin="$1"
  (
    cd graphiti
    # Exact tag on HEAD
    if git describe --tags --exact-match HEAD 2>/dev/null | grep -qx "$pin"; then
      exit 0
    fi
    # Branch name checked out
    if [[ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)" == "$pin" ]]; then
      exit 0
    fi
    # Pin resolves to the same commit as HEAD
    if git rev-parse --verify -q "${pin}^{commit}" >/dev/null 2>&1; then
      [[ "$(git rev-parse HEAD)" == "$(git rev-parse "${pin}^{commit}")" ]] && exit 0
    fi
    exit 1
  )
}

# ── 1. Prerequisites ──────────────────────────────────────────────
info "Checking prerequisites..."
command -v docker >/dev/null  || die "docker not found. Install: https://docs.docker.com/get-docker/"
docker info >/dev/null 2>&1   || die "Docker daemon not running. Start Docker Desktop (or the docker service) and re-run."
command -v uv >/dev/null      || die "uv not found. Install: curl -LsSf https://astral.sh/uv/install.sh | sh"
command -v jq >/dev/null      || die "jq not found. Install via your package manager (brew install jq / apt install jq)"
command -v git >/dev/null     || die "git not found."
ok "Prerequisites present."

# ── 2. .env ───────────────────────────────────────────────────────
if [[ ! -f .env ]]; then
  info "No .env found — copying from .env.example."
  cp .env.example .env
  prompt_provider_and_key
fi

set -a; source .env; set +a

LLM_PROVIDER="${LLM_PROVIDER:-openai}"
case "$LLM_PROVIDER" in
  openai|anthropic|gemini|groq) ;;
  ollama)
    warn "LLM_PROVIDER=ollama is not supported by this Graphiti MCP pin (defaults to OpenAI and fails without a key)."
    warn "Pick openai / anthropic / gemini / groq instead."
    prompt_provider_and_key
    set -a; source .env; set +a
    LLM_PROVIDER="${LLM_PROVIDER:-openai}"
    case "$LLM_PROVIDER" in
      openai|anthropic|gemini|groq) ;;
      *) die "Unsupported LLM_PROVIDER='$LLM_PROVIDER' after prompt." ;;
    esac
    ;;
  *) die "Unknown LLM_PROVIDER='$LLM_PROVIDER' in .env" ;;
esac

# Re-prompt when .env exists but the active provider key is still empty.
if ! provider_key_ok; then
  warn "LLM_PROVIDER=$LLM_PROVIDER but its API key is empty — prompting again."
  prompt_provider_and_key
  set -a; source .env; set +a
  LLM_PROVIDER="${LLM_PROVIDER:-openai}"
  provider_key_ok || die "Still missing API key for LLM_PROVIDER=$LLM_PROVIDER after prompt."
fi

ok ".env looks good (provider=$LLM_PROVIDER)."

# ── 3. Clone Graphiti at pinned version ───────────────────────────
GRAPHITI_VERSION="${GRAPHITI_VERSION:-v0.29.0}"
if [[ -d graphiti && ! -e graphiti/.git ]]; then
  warn "graphiti/ exists but is not a git clone (missing graphiti/.git)."
  die "Remove with \`rm -rf graphiti\` and re-run ./install.sh, or fix the clone manually. Do not clone into an existing non-git directory."
fi
if [[ ! -d graphiti/.git ]]; then
  # git clone --branch only accepts tags/branches, not bare commit SHAs.
  if [[ "$GRAPHITI_VERSION" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
    warn "Fresh install only supports tag/branch via git clone --branch (not bare commit SHAs)."
    die "Set GRAPHITI_VERSION to a tag or branch, or clone manually / use ./scripts/update-graphiti.sh after a proper clone."
  fi
  info "Cloning Graphiti (this happens once)..."
  # --branch accepts a tag or branch name and checks it out in one step.
  git clone --depth 1 --branch "$GRAPHITI_VERSION" \
    https://github.com/getzep/graphiti.git graphiti
  ok "Graphiti cloned at $GRAPHITI_VERSION."
else
  info "Graphiti already cloned. (To update: ./scripts/update-graphiti.sh <ref>)"
  if graphiti_matches_pin "$GRAPHITI_VERSION"; then
    ok "graphiti/ matches GRAPHITI_VERSION=$GRAPHITI_VERSION."
  else
    warn "graphiti/ does not match GRAPHITI_VERSION=$GRAPHITI_VERSION (HEAD=$(cd graphiti && git rev-parse --short HEAD))."
    warn "Run: ./scripts/update-graphiti.sh $GRAPHITI_VERSION"
    warn "Install will continue on this drifted tree; MCP/Neo4j may misbehave until you update."
  fi
fi

info "Installing Graphiti MCP server dependencies (uv sync)..."
( cd graphiti/mcp_server && uv sync )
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
choices=""
while true; do
  read -rp "> " choices
  choices="${choices#"${choices%%[![:space:]]*}"}"
  choices="${choices%"${choices##*[![:space:]]}"}"
  if [[ -z "$choices" ]]; then
    warn "Please enter at least one number (1-4)."
    continue
  fi
  valid=1
  has_skip=0
  has_client=0
  for c in $choices; do
    case "$c" in
      1|2|3) has_client=1 ;;
      4) has_skip=1 ;;
      *) warn "Unknown choice '$c'. Enter space-separated numbers 1-4."; valid=0; break ;;
    esac
  done
  [[ "$valid" -eq 1 ]] || continue
  if [[ "$has_skip" -eq 1 && "$has_client" -eq 1 ]]; then
    warn "Choice 4 (skip) cannot be combined with 1–3. Pick clients, or 4 alone."
    continue
  fi
  break
done

for c in $choices; do
  case "$c" in
    1) install_cursor "$LAUNCHER" ;;
    2) install_claude_desktop "$LAUNCHER" ;;
    3) install_claude_code "$LAUNCHER" ;;
    4) warn "Skipping MCP client config. See mcp-clients/ for snippets." ;;
  esac
done

# ── 7. Copy skill + rule into Cursor ──────────────────────────────
for c in $choices; do
  if [[ "$c" == "1" ]]; then
    CURSOR_SKILLS_DIR="$HOME/.cursor/skills"
    CURSOR_RULES_DIR="$HOME/.cursor/rules"
    info "Installing skill + rule into Cursor..."
    mkdir -p "$CURSOR_SKILLS_DIR" "$CURSOR_RULES_DIR"
    if [[ -d "$CURSOR_SKILLS_DIR/agent-memory-handoff" ]]; then
      warn "Cursor skill already present — leaving unchanged (may be stale vs repo). To refresh: remove $CURSOR_SKILLS_DIR/agent-memory-handoff then re-run, or copy manually from skills/."
    else
      cp -r skills/agent-memory-handoff "$CURSOR_SKILLS_DIR/"
      ok "Installed Cursor skill: agent-memory-handoff"
    fi
    if [[ -f "$CURSOR_RULES_DIR/graphiti-memory-protocol.mdc" ]]; then
      warn "Cursor rule already present — leaving unchanged (may be stale vs repo). To refresh: remove $CURSOR_RULES_DIR/graphiti-memory-protocol.mdc then re-run, or copy manually from rules/."
    else
      cp rules/graphiti-memory-protocol.mdc "$CURSOR_RULES_DIR/"
      ok "Installed Cursor rule: graphiti-memory-protocol.mdc"
    fi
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
