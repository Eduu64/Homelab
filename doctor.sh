#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker compose config --quiet
docker compose ps
docker compose exec -T proxy nginx -t
docker stats --no-stream
docker system df
free -h
df -h /
