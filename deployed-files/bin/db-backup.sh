#!/usr/bin/env bash
set -euo pipefail
cd ~/vaapukka-server/henkimaailma-be
out=~/backups/henkimaailma_$(date +%F).dump
docker compose exec -T henkimaailma-db sh -c 'pg_dump -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' > "$out"
chmod 600 "$out"
find ~/backups -name 'henkimaailma_*.dump' -mtime +14 -delete