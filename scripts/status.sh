#!/usr/bin/env bash
# status.sh — show whether Neo4j and the MCP launcher are healthy.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "── Neo4j container ──"
docker ps --filter "name=agent-memory-neo4j" \
  --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" || true

status="$(docker inspect --format='{{.State.Health.Status}}' agent-memory-neo4j 2>/dev/null || echo "not-running")"
echo "Health: $status"

echo ""
echo "── Graphiti install ──"
if [[ -d "$PROJECT_ROOT/graphiti/mcp_server" ]]; then
  cd "$PROJECT_ROOT/graphiti"
  echo "Cloned at: $(git rev-parse --short HEAD) ($(git describe --tags --always 2>/dev/null || echo 'no tag'))"
else
  echo "Not installed. Run $PROJECT_ROOT/install.sh."
fi

echo ""
echo "── MCP launcher ──"
if [[ -x "$PROJECT_ROOT/scripts/run-mcp.sh" ]]; then
  echo "run-mcp.sh: present and executable"
else
  echo "run-mcp.sh: MISSING or not executable"
fi
