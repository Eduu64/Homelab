#!/bin/sh
set -eu
cd "$(dirname "$0")"

case "${1:-}" in
 ''|--http) ;;
 *) echo 'Uso: sh install.sh' >&2; exit 2 ;;
esac

set -- -f compose.yml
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

docker compose "$@" config --quiet
sh ./networks.sh
mkdir -p nginx/generated-lan
printf 'allow %s;\ndeny all;\n' "$lan_cidr" > nginx/generated-lan/access.tmp
mv nginx/generated-lan/access.tmp nginx/generated-lan/access.conf

docker compose "$@" run --rm --no-deps proxy nginx -t
docker compose "$@" up -d --no-deps proxy
docker compose "$@" exec -T proxy nginx -t
docker compose "$@" exec -T proxy nginx -s reload
docker compose "$@" ps proxy
