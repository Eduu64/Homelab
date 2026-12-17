#!/usr/bin/env bash
set -euo pipefail
umask 077
root=${HOMELAB_ROOT:-$HOME}
dest=${1:?Indica un directorio de copias fuera de los datos}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd)
stamp=$(date -u +%Y%m%dT%H%M%SZ)
out=$(mktemp -d "$dest/.backup-$stamp.XXXXXX")
docker pull alpine:3.22
active=""
cleanup(){ if [[ -n "$active" ]]; then docker start "$active" >/dev/null || true; fi; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
for spec in 'QUIZES docker-compose.yml quizbox /data' 'Drive-PDF docker-compose.yml drive /app/library /app/annotations' 'Boletines docker-compose.yml opoalerta /app/data' 'Homelab compose.yml pcmonitor /data' 'Latex-Studio compose.yml editor /projects'; do
 read -ra a <<< "$spec"
 project=${a[0]}
 cd "$root/$project"
 # Find the service by its persistent mount, not its container name.
 id=""
 for candidate in $(docker compose -f "${a[1]}" ps -q); do
  if docker inspect -f '{{range .Mounts}}{{println .Destination}}{{end}}' "$candidate" | grep -Fxq "${a[3]}"; then id=$candidate; break; fi
 done
 [[ -n "$id" ]] || { echo "No se encuentra el servicio activo de $project" >&2; exit 1; }
 docker stop "$id" >/dev/null
 active=$id
 for mount in "${a[@]:3}"; do
  name="$project-${mount##*/}.tar.gz"
  docker run --rm --label homelab.efimero --network none --read-only --volumes-from "$id":ro alpine:3.22 tar -czf - -C "$mount" . > "$out/$name"
  gzip -t "$out/$name"
 done
 docker start "$id" >/dev/null
 active=""
done
(cd "$out"; sha256sum ./*.tar.gz > SHA256SUMS)
mv "$out" "$dest/$stamp"
echo "Copia: $dest/$stamp"
