#!/bin/sh
set -eu
cd "$(dirname "$0")"

case "${1:-}" in
 '') set -- -f compose.yml ;;
 --tailscale) set -- -f compose.yml -f compose.tailscale.yml ;;
 *) echo 'Uso: sh install.sh [--tailscale]' >&2; exit 2 ;;
esac
if [ "${HOMELAB_HOST_METRICS:-0}" = 1 ]; then
 if [ "${HOMELAB_RUST_METRICS:-0}" = 1 ]; then
  echo "Elige un modo de métricas por ejecución." >&2; exit 2
 fi
 if ! systemctl is-active --quiet homelab-docker-metrics.service || [ ! -S /run/homelab-docker-metrics/metrics.sock ]; then
  echo "Ejecuta ./instalar-metricas-host.sh y comprueba su socket." >&2; exit 2
 fi
 set -- "$@" -f compose.metrics-host.yml
elif [ "${HOMELAB_RUST_METRICS:-0}" = 1 ]; then
 set -- "$@" -f compose.metrics-rust.yml
fi
drive_estado=${HOMELAB_DRIVE_ESTADO:-../Drive-PDF/estado}
if [ -d "$drive_estado" ]; then
 HOMELAB_DRIVE_ESTADO=$(cd "$drive_estado" && pwd)
 export HOMELAB_DRIVE_ESTADO
 set -- "$@" -f compose.drive-estado.yml
fi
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

for file in server.crt server.key; do
 test -s "private-access/tls/$file" || { echo "Falta private-access/tls/$file. Ejecuta ./certificado-lan.sh." >&2; exit 2; }
done
openssl x509 -in private-access/tls/server.crt -noout -checkip "$HOMELAB_LAN_IP" -checkend 0 >/dev/null
test -s private-access/totp || { echo "Configura private-access/totp antes de instalar." >&2; exit 2; }
# Clave compartida entre CrowdSec y el servicio de acceso (bouncer). Se genera
# una vez; private-access es 0700, así que el fichero puede ser legible dentro
# de los contenedores (CrowdSec corre sin CAP_DAC_OVERRIDE y acceso como 65534).
if [ ! -s private-access/crowdsec-bouncer-key ]; then
 (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > private-access/crowdsec-bouncer-key)
fi
chmod 0444 private-access/crowdsec-bouncer-key
# Clave del cortafuegos del host (SSH); se usa si ejecutas ./instalar-bloqueo-ssh.sh.
if [ ! -s private-access/crowdsec-firewall-key ]; then
 (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > private-access/crowdsec-firewall-key)
fi
chmod 0444 private-access/crowdsec-firewall-key
# IPs propias que CrowdSec nunca debe bloquear (separadas por espacios).
python3 - "${HOMELAB_IP_CONFIANZA:-}" > private-access/crowdsec-confianza.tmp <<'PY'
import ipaddress, sys
ips, cidrs = ["127.0.0.1"], []
for item in sys.argv[1].replace(",", " ").split():
    net = ipaddress.ip_network(item, strict=False)
    (cidrs if "/" in item else ips).append(str(net if "/" in item else net.network_address))
print("name: homelab/confianza")
print('description: "Dispositivos propios (HOMELAB_IP_CONFIANZA)"')
print("whitelist:")
print('  reason: "Dispositivo de confianza"')
print("  ip: [" + ", ".join(f'"{i}"' for i in ips) + "]")
if cidrs:
    print("  cidr: [" + ", ".join(f'"{c}"' for c in cidrs) + "]")
PY
chmod 0444 private-access/crowdsec-confianza.tmp
mv private-access/crowdsec-confianza.tmp private-access/crowdsec-confianza.yaml
mkdir -p seguridad
if [ -s observabilidad/history-volume ]; then
 HOMELAB_HISTORY_VOLUME=$(cat observabilidad/history-volume)
 export HOMELAB_HISTORY_VOLUME
 docker volume inspect "$HOMELAB_HISTORY_VOLUME" >/dev/null
fi
test -f observabilidad/.env || { echo "Configura observabilidad/.env antes de arrancar." >&2; exit 2; }
docker compose "$@" config --quiet
HOMELAB_DISCORD=${HOMELAB_DISCORD:-1}
export HOMELAB_DISCORD
if [ "$HOMELAB_DISCORD" = 1 ]; then
 export HOMELAB_DISCORD COMPOSE_PROFILES="${COMPOSE_PROFILES:+$COMPOSE_PROFILES,}discord"
fi
sudo install -d -m 0700 /run/homelab-poweroff
sh ./networks.sh
sh ./build-shared.sh
mkdir -p nginx/generated-lan
printf 'allow %s;\ndeny all;\n' "$lan_cidr" > nginx/generated-lan/access.tmp
mv nginx/generated-lan/access.tmp nginx/generated-lan/access.conf
# QuizBox: la edición va ligada al login TOTP. Nginx añade una clave interna
# aleatoria a las peticiones ya autenticadas; nadie tiene que escribirla.
if [ ! -s private-access/quizes-write-key ]; then
 (umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > private-access/quizes-write-key)
fi
printf 'map $backend $quiz_write_token {\n default "";\n "quizes:8080" "%s";\n}\n' "$(cat private-access/quizes-write-key)" > nginx/generated-lan/quiz-key.tmp
chmod 0444 nginx/generated-lan/quiz-key.tmp
mv -f nginx/generated-lan/quiz-key.tmp nginx/generated-lan/quiz-key.conf
if [ -d ../QUIZES ] && ! grep -q '^QUIZES_WRITE_TOKEN=' ../QUIZES/.env 2>/dev/null; then
 (umask 077; printf 'QUIZES_WRITE_TOKEN=%s\n' "$(cat private-access/quizes-write-key)" >> ../QUIZES/.env)
 echo "QuizBox: vuelve a arrancarlo (docker compose up -d en ../QUIZES) para aplicar la clave."
fi

docker compose "$@" build proxy acceso crowdsec
docker compose "$@" run --rm --no-deps --entrypoint nginx proxy -t
if docker inspect pcmonitor >/dev/null 2>&1 && [ ! -s observabilidad/history-volume ]; then
 echo "Detectado Monitor anterior: ejecuta ./migrar-monitor.sh antes de instalar." >&2; exit 1
fi
if [ "${HOMELAB_HOST_METRICS:-0}" = 1 ]; then
 docker compose --profile legacy-metrics "$@" build docker-metrics
else
 docker compose "$@" build docker-metrics
fi
if [ "${HOMELAB_RUST_METRICS:-0}" = 1 ]; then
 docker compose "$@" build metrics-cache
fi
docker compose "$@" up -d
if [ "${HOMELAB_HOST_METRICS:-0}" = 1 ]; then
 docker compose --profile legacy-metrics "$@" stop docker-metrics
fi
docker compose "$@" exec -T proxy nginx -t
docker compose "$@" exec -T proxy nginx -s reload
docker compose "$@" ps proxy
printf 'Portal LAN: https://%s/\n' "$HOMELAB_LAN_IP"
