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
projects=(QUIZES Monitor Drive-PDF Boletines Latex-Studio Homelab)
containers=(quizbox pcmonitor mi_drive opoalerta '' homelab-proxy-1)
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

(cd "$root/Homelab"; sh networks.sh)
for i in 0 1 2 3 4; do
  project=${projects[i]}
  dir="$root/$project"
  printf '\n=== %s ===\n' "$project"
  compose "$dir" "${files[i]}" up -d --build --remove-orphans --wait --wait-timeout 180
  compose "$dir" "${files[i]}" ps
done

printf '\n=== Homelab ===\n'
(cd "$root/Homelab"; sh install.sh)
compose "$root/Homelab" "${files[5]}" up -d --remove-orphans --wait --wait-timeout 90
proxy=$(compose "$root/Homelab" "${files[5]}" ps -q proxy)
published=$(docker inspect -f '{{range $port,$bindings := .NetworkSettings.Ports}}{{if $bindings}}{{println $port}}{{end}}{{end}}' "$proxy")
if grep -qx '443/tcp' <<<"$published"; then
  echo 'El proxy Homelab todavÃ­a publica el puerto 443.' >&2
  exit 1
fi
compose "$root/Homelab" "${files[5]}" exec -T proxy nginx -t
for port in 80 8088 8080 8090 3000 8840; do
  url="http://$lan:$port/"
  status=$(curl --noproxy '*' --retry 4 --retry-all-errors --retry-delay 2 --max-time 15 -sS -o /dev/null -w '%{http_code}' "$url")
  printf '%s  %s\n' "$status" "$url"
  [[ "$status" == 200 ]]
done
monitor_ok=false
for ((attempt=1; attempt<=8; attempt++)); do
  if curl --noproxy '*' --max-time 5 -fsS "http://$lan:8088/api/status" |
    python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if isinstance(d.get("metrics"),dict) and isinstance(d.get("containers"),list) else 1)' 2>/dev/null; then
    monitor_ok=true
    break
  fi
  sleep 3
done
if ! "$monitor_ok"; then
  echo 'Monitor todavía no devuelve métricas y contenedores.' >&2
  exit 1
fi
curl --noproxy '*' --max-time 15 -fsS "http://$lan:8080/api/tree" |
  python3 -c 'import json,sys; d=json.load(sys.stdin); assert isinstance(d,list); print("Tests visibles en QUIZES:",sum(not x.get("dir",False) for x in d))'
curl --noproxy '*' --max-time 15 -fsS "http://$lan:8090/api/health" >/dev/null
curl --noproxy '*' --max-time 15 -fsS "http://$lan:3000/api/health" >/dev/null
curl --noproxy '*' --max-time 15 -fsS "http://$lan:3000/api/convocatorias?pagina=1" |
  python3 -c 'import json,sys; d=json.load(sys.stdin); assert isinstance(d["items"],list); print("Convocatorias en Boletines:",d["total"])'

curl --noproxy '*' --max-time 15 -fsS -H 'X-Studio-Request: 1' "http://$lan:8840/api/projects" | python3 -c 'import json,sys; assert isinstance(json.load(sys.stdin),list)'

if "$prune"; then
  printf '\n=== ImÃ¡genes sin contenedor asociado ===\n'
  docker image prune -a -f
fi
printf '\nComprobaciones completadas.\n'

