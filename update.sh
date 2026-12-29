#!/usr/bin/env bash
set -euo pipefail

COMPOSE_FILE="/opt/streamstash/docker-compose.yml"

if [[ ! -f "$COMPOSE_FILE" ]]; then
  echo "StreamStash compose file not found at $COMPOSE_FILE." >&2
  exit 1
fi

echo "Updating StreamStash..."
docker compose -f "$COMPOSE_FILE" pull
docker compose -f "$COMPOSE_FILE" up -d
docker image prune -f >/dev/null
echo "StreamStash is up to date."
