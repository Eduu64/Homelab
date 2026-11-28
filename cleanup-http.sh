#!/bin/sh
# Remove only the obsolete configuration from the former HTTPS proxy.
set -eu
cd "$(dirname "$0")"
case "${1:-}" in
 ''|--dry-run) apply=false ;;
 --apply) apply=true ;;
 *) echo 'Uso: sh cleanup-http.sh [--dry-run|--apply]' >&2; exit 2 ;;
esac

cid=$(docker compose -f compose.yml ps -q proxy)
[ -n "$cid" ] || { echo 'El proxy HTTP debe estar funcionando.' >&2; exit 1; }
if ! docker inspect -f '{{.State.Running}}' "$cid" | grep -qx true; then
 echo 'El proxy debe estar funcionando.' >&2
 exit 1
fi
docker compose -f compose.yml exec -T proxy nginx -t
if docker inspect -f '{{range $port,$bind := .NetworkSettings.Ports}}{{if $bind}}{{$port}}{{println}}{{end}}{{end}}' "$cid" | grep -qx '443/tcp'; then
 echo 'El proxy aún publica 443. Aplica la configuración HTTP antes de limpiar.' >&2
 exit 1
fi

mounts=$(docker inspect -f '{{range .Mounts}}{{println .Source}}{{end}}' "$cid")
for dir in nginx/generated nginx/generated-https; do
 if printf '%s\n' "$mounts" | grep -Fxq "$(pwd -P)/$dir"; then
  echo "El proxy todavía monta $dir." >&2
  exit 1
 fi
 if [ -L "$dir" ]; then
  echo "Se omite el enlace simbólico $dir." >&2
  exit 1
 fi
done

for file in compose.https.yml nginx/generated/default.conf nginx/generated/monitor.conf \
  nginx/generated/quizes.conf nginx/generated/drive.conf nginx/generated/boletines.conf \
  nginx/generated-https/sites.conf; do
 if [ -f "$file" ] && [ ! -L "$file" ]; then
  printf '%s\n' "$file"
  if "$apply"; then rm -- "$file"; fi
 fi
done
if "$apply"; then
 for dir in nginx/generated nginx/generated-https; do
  if [ -d "$dir" ]; then
   rmdir -- "$dir" 2>/dev/null || printf 'Se conserva %s porque contiene otros archivos.\n' "$dir"
  fi
 done
fi

network=boletines_interna
if docker network inspect "$network" >/dev/null 2>&1; then
 printf '\nRed antigua %s. Contenedores asociados:\n' "$network"
 docker network inspect -f '{{range .Containers}}{{println .Name}}{{end}}' "$network"
fi

