#!/usr/bin/env bash
set -euo pipefail

prune=false
case "${1:-}" in
  '') ;;
  --prune-unused-images) prune=true ;;
  *) echo "Uso: bash $0 [--prune-unused-images]" >&2; exit 2 ;;
esac

root=${HOMELAB_ROOT:-"$HOME"}
lan=${HOMELAB_LAN_IP:-192.168.1.94}
projects=(QUIZES Drive-PDF Boletines Latex-Studio Homelab)
containers=(quizbox mi_drive opoalerta '' homelab-proxy-1)
declare -A seen
compose() ( cd "$1"; docker compose -f "$2" "${@:3}"; )
files=()

for i in "${!projects[@]}"; do
  project=${projects[i]}
  dir="$root/$project"
  file="$dir/docker-compose.yml"
  if [[ $project == Homelab || $project == Latex-Studio ]]; then file="$dir/compose.yml"; fi
  [[ -f "$file" ]] || { echo "Falta $file" >&2; exit 1; }
  files+=("$file")
  name=$(compose "$dir" "$file" config --format json |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["name"])')
  if [[ -n "${seen[$name]:-}" ]]; then
    echo "Nombre Compose compartido por $project y ${seen[$name]}. Se cancela la limpieza de huÃ©rfanos." >&2
    exit 1
  fi
  seen[$name]=$project
  if [[ -n "${containers[i]}" ]] && docker container inspect "${containers[i]}" >/dev/null 2>&1; then
    existing=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "${containers[i]}")
    [[ "$name" == "$existing" ]] || {
      echo "$project usa $name, pero el contenedor existente pertenece a $existing." >&2; exit 1;
    }
  fi
done

quiz_dir="$root/QUIZES"
next_mount=$(compose "$quiz_dir" "${files[0]}" config --format json |
  python3 -c 'import json,sys; print(next((v["source"] for v in json.load(sys.stdin)["services"]["quizbox"]["volumes"] if v["target"]=="/data" and v["type"]=="bind"),""))')
[[ -n "$next_mount" && -d "$next_mount" ]] || { echo 'No existe la carpeta de tests configurada.' >&2; exit 1; }
if docker container inspect quizbox >/dev/null 2>&1; then
  current_mount=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{println .Source}}{{end}}{{end}}' quizbox)
  if [[ "$current_mount" != "$next_mount" && "${QUIZES_ACCEPT_NEW_MOUNT:-0}" != 1 ]]; then
    printf 'QUIZES cambiarÃ­a de carpeta.\nActual: %s\nNueva: %s\nComprueba la copia antes de continuar.\n' "$current_mount" "$next_mount" >&2
    exit 1
  fi
fi
printf 'Datos de QUIZES: %s\n' "$next_mount"

(cd "$root/Homelab"; sh networks.sh; sh build-shared.sh)
for i in 0 1 2 3; do
  project=${projects[i]}
  dir="$root/$project"
  printf '\n=== %s ===\n' "$project"
  compose "$dir" "${files[i]}" up -d --build --remove-orphans --wait --wait-timeout 180
  compose "$dir" "${files[i]}" ps
done

printf '\n=== Homelab ===\n'
(cd "$root/Homelab"; sh install.sh)
(cd "$root/Homelab"; sh doctor.sh)
if "$prune"; then
  printf '\n=== ImÃ¡genes sin contenedor asociado ===\n'
  docker image prune -a -f
fi
printf '\nComprobaciones completadas.\n'

