#!/bin/sh
set -eu
cd "$(dirname "$0")"

case "${1:-}" in
 '') set -- -f compose.yml ;;
 --tailscale) set -- -f compose.yml -f compose.tailscale.yml ;;
 *) echo 'Uso: sh install.sh [--tailscale]' >&2; exit 2 ;;
esac
if [ -z "${HOMELAB_LAN_IP:-}" ]; then
 HOMELAB_LAN_IP=$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1);exit}}')
fi
: "${HOMELAB_LAN_IP:?No se detectó una IPv4 LAN}"
export HOMELAB_LAN_IP
lan_cidr=${HOMELAB_LAN_CIDR:-192.168.1.0/24}
case "$lan_cidr" in
 ''|*[!0-9./]*) echo 'HOMELAB_LAN_CIDR debe ser un CIDR IPv4' >&2; exit 2 ;;
esac
if ! printf '%s\n' "$lan_cidr" | awk -F '[./]' '
 NF != 5 || $0 !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/ { exit 1 }
 $1 > 255 || $2 > 255 || $3 > 255 || $4 > 255 || $5 < 1 || $5 > 32 { exit 1 }
'; then
 echo 'HOMELAB_LAN_CIDR debe identificar una subred IPv4 de confianza' >&2
 exit 2
fi

test -s private-access/totp || { echo "Configura private-access/totp antes de instalar." >&2; exit 2; }
docker compose "$@" config --quiet
sh ./networks.sh
sh ./build-shared.sh
mkdir -p nginx/generated-lan
printf 'allow %s;\ndeny all;\n' "$lan_cidr" > nginx/generated-lan/access.tmp
mv nginx/generated-lan/access.tmp nginx/generated-lan/access.conf

docker compose "$@" run --rm --no-deps proxy nginx -t
docker compose -p "${MONITOR_PROJECT:-monitor}" -f observabilidad/docker-compose.yml up -d --build
docker compose "$@" up -d
docker compose "$@" exec -T proxy nginx -t
docker compose "$@" exec -T proxy nginx -s reload
docker compose "$@" ps proxy
printf 'Portal LAN: http://%s/\n' "$HOMELAB_LAN_IP"
