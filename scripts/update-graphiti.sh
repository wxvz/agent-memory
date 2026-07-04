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

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <git-ref>" >&2
  exit 1
fi
REF="$1"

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
  # Use a temp file to safely update GRAPHITI_VERSION
  tmp="$(mktemp)"
  if grep -q '^GRAPHITI_VERSION=' "$PROJECT_ROOT/.env"; then
    sed "s|^GRAPHITI_VERSION=.*|GRAPHITI_VERSION=$REF|" "$PROJECT_ROOT/.env" > "$tmp"
  else
    { cat "$PROJECT_ROOT/.env"; echo "GRAPHITI_VERSION=$REF"; } > "$tmp"
  fi
  mv "$tmp" "$PROJECT_ROOT/.env"
  echo "Updated GRAPHITI_VERSION=$REF in .env"
fi
