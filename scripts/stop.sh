#!/usr/bin/env bash
# stop.sh — stop Neo4j (data is preserved in the Docker volume).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"
docker compose stop neo4j
echo "Stopped. Run ./scripts/start.sh to bring it back up."
