#!/usr/bin/env bash
# update-graphiti.sh — bump the pinned Graphiti version and refresh the clone.
#
# Usage:
#   ./scripts/update-graphiti.sh v0.30.0       # tag
#   ./scripts/update-graphiti.sh main          # branch
#   ./scripts/update-graphiti.sh <commit-sha>  # pin to a commit
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
GRAPHITI_DIR="$PROJECT_ROOT/graphiti"

# set_env_var_safe NAME VALUE — update/append KEY="escaped VALUE" in .env
# (compose-safe double quotes; escapes \, ", $, `).
set_env_var_safe() {
  local name="$1" value="$2"
  local env_file="$PROJECT_ROOT/.env"
  if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    echo "ERROR: Refusing to write newline characters into $name" >&2
    exit 1
  fi
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//\$/\\\$}"
  value="${value//\`/\\\`}"
  local line_out="${name}=\"${value}\""
  local tmp; tmp="$(mktemp)"
  local found=0
  if [[ -f "$env_file" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "${name}="* ]]; then
        printf '%s\n' "$line_out" >> "$tmp"
        found=1
      else
        printf '%s\n' "$line" >> "$tmp"
      fi
    done < "$env_file"
  fi
  if [[ "$found" -eq 0 ]]; then
    printf '%s\n' "$line_out" >> "$tmp"
  fi
  mv -f "$tmp" "$env_file"
}

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <git-ref>" >&2
  exit 1
fi
REF="$1"

if [[ "$REF" == *$'\n'* || "$REF" == *$'\r'* ]]; then
  echo "ERROR: git ref must not contain newlines" >&2
  exit 1
fi
if [[ -z "$REF" || ! "$REF" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]]; then
  echo "WARNING: git ref '$REF' looks unusual; continuing anyway." >&2
fi

if [[ ! -d "$GRAPHITI_DIR/.git" ]]; then
  echo "ERROR: graphiti/ is not a git clone. Run install.sh first." >&2
  exit 1
fi

cd "$GRAPHITI_DIR"
git fetch --tags origin
git checkout "$REF"
echo "Checked out $REF"

# Refresh the lockfile / venv in case deps changed.
cd "$GRAPHITI_DIR/mcp_server"
uv sync
echo "Dependencies refreshed."

# Persist the new ref into .env
if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set_env_var_safe "GRAPHITI_VERSION" "$REF"
  echo "Updated GRAPHITI_VERSION=$REF in .env"
fi
