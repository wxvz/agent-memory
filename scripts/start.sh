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

# Load ports/credentials so status messages match Compose (which also reads .env).
set -a
# shellcheck disable=SC1091
source "$PROJECT_ROOT/.env"
set +a

# Neo4j Docker AUTH is "user/password"; a '/' in the password breaks parsing.
if [[ "${NEO4J_PASSWORD:-}" == *"/"* ]]; then
  echo "ERROR: NEO4J_PASSWORD must not contain '/' (Neo4j Docker uses '/' as the user/password delimiter in NEO4J_AUTH)." >&2
  echo "       Change NEO4J_PASSWORD in $PROJECT_ROOT/.env and re-run." >&2
  exit 1
fi

if [[ "${NEO4J_HTTP_PORT:-7474}" != "7474" ]]; then
  echo "NOTE: Browser UI is http://localhost:${NEO4J_HTTP_PORT} (host map); container healthcheck still probes internal :7474." >&2
fi

cd "$PROJECT_ROOT"
if ! docker compose up -d neo4j; then
  echo "ERROR: docker compose failed to start neo4j. Is Docker running? Check: docker compose logs neo4j" >&2
  exit 1
fi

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
echo "  Tip: docker compose logs neo4j  (or ./scripts/status.sh)" >&2
docker compose logs neo4j | tail -30 >&2
exit 1
