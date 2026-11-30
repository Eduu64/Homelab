#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker compose ps proxy
docker compose exec -T proxy nginx -t
lan_ip=${HOMELAB_LAN_IP:-192.168.1.94}
failed=0
check() {
 url=$1
 shift
 code=$(curl --noproxy '*' --max-time 15 -sS -o /dev/null -w '%{http_code}' "$@" "$url") || failed=1
 printf '%s  %s\n' "$code" "$url"
 case "$code" in 2??|3??) ;; *) failed=1 ;; esac
}
for port in 80 8088 8080 8090 3000 8840; do check "http://$lan_ip:$port/"; done
exit "$failed"
