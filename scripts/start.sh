#!/usr/bin/env bash
# start.sh — bring up Neo4j and verify it's healthy.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ ! -f "$PROJECT_ROOT/.env" ]]; then
  echo "ERROR: no .env found at $PROJECT_ROOT/.env" >&2
  echo "       Run: cp .env.example .env  and fill it in." >&2
  exit 1
fi

cd "$PROJECT_ROOT"
docker compose up -d neo4j

echo "Waiting for Neo4j to become healthy..."
for i in {1..30}; do
  status="$(docker inspect --format='{{.State.Health.Status}}' agent-memory-neo4j 2>/dev/null || echo "starting")"
  if [[ "$status" == "healthy" ]]; then
    echo "✓ Neo4j is healthy (http://localhost:${NEO4J_HTTP_PORT:-7474})"
    exit 0
  fi
  sleep 2
done
echo "✗ Neo4j did not become healthy within 60s." >&2
docker compose logs neo4j | tail -30 >&2
exit 1
