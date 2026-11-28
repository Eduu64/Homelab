#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker compose exec -T proxy nginx -t
docker compose exec -T proxy nginx -s reload
