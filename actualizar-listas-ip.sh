#!/bin/sh
# Descarga una lista pública de IPs maliciosas (FireHOL level1) y la importa
# en el CrowdSec local como bloqueos de 7 días. Solo se ejecuta cuando tú lo
# lanzas: es una descarga (GET) desde este equipo, no se envía nada.
# Uso: ./actualizar-listas-ip.sh [días]
set -eu
cd "$(dirname "$0")"
days=${1:-7}
case "$days" in ''|*[!0-9]*) echo "Indica los días como número" >&2; exit 2 ;; esac
url=${HOMELAB_LISTA_IP_URL:-https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_level1.netset}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --proto '=https' --max-time 60 --max-filesize 5000000 "$url" -o "$work/lista"
# FireHOL level1 incluye rangos privados y reservados (bogons): se descartan
# para no bloquear tu propia LAN, Docker ni Tailscale.
python3 - "$work/lista" > "$work/rangos" <<'PY'
import ipaddress, sys
kept = 0
for line in open(sys.argv[1], encoding="ascii", errors="ignore"):
    line = line.split("#", 1)[0].strip()
    if not line:
        continue
    try:
        net = ipaddress.ip_network(line, strict=False)
    except ValueError:
        continue
    if not net.is_global or net.prefixlen < 8:
        continue
    print(net)
    kept += 1
if kept == 0:
    sys.exit("La lista descargada no contiene rangos válidos")
PY
n=$(wc -l < "$work/rangos")
docker compose exec -T crowdsec cscli decisions delete --origin cscli-import >/dev/null 2>&1 || true
docker compose exec -T crowdsec cscli decisions import --input - --format values --scope range \
 --duration "$((days * 24))h" --reason "lista-publica-firehol" < "$work/rangos"
printf 'Importados %s rangos públicos, válidos durante %s días.\n' "$n" "$days"
