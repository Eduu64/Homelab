#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
legacy_dir=${1:?Uso: ./migrar-monitor.sh /ruta/al/Monitor [--tailscale]}
shift
test -f "$legacy_dir/.env"
project=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' pcmonitor)
history=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' pcmonitor)
test -n "$project" && test -n "$history"
docker volume inspect "$history" >/dev/null
umask 077
if [[ ! -e observabilidad/.env ]]; then cp "$legacy_dir/.env" observabilidad/.env; fi
printf '%s\n' "$history" > observabilidad/history-volume
test -s private-access/totp || { echo "Configura primero el secreto TOTP de Homelab." >&2; exit 1; }
docker compose -p "$project" -f "$legacy_dir/docker-compose.yml" stop
exec ./install.sh "$@"
