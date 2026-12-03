#!/bin/sh
set -eu
cd "$(dirname "$0")"

warn() {
    printf '%s\n' "$1" >&2
    logger -t homelab-certificado -p user.warning -- "$1"
}

cert=private-access/tls/server.crt
if [ ! -r "$cert" ]; then
    warn "No se puede leer $cert. Comprueba el certificado y los permisos del usuario de la comprobación."
    exit 1
fi
if ! expiry=$(openssl x509 -in "$cert" -noout -enddate); then
    warn "No se puede interpretar $cert."
    exit 1
fi

if [ -n "${HOMELAB_LAN_INTERFACE:-}" ]; then
    lan_ips=$(ip -4 -o addr show dev "$HOMELAB_LAN_INTERFACE" scope global |
        awk '{split($4, address, "/"); print address[1]}')
else
    lan_ips=$(ip -4 route get 1.1.1.1 |
        awk '{for (i=1; i<NF; i++) if ($i=="src") {print $(i+1); exit}}')
fi

failed=0
# word splitting selects individual IPv4 addresses returned by ip.
set -f
set -- $lan_ips
if [ "$#" -ne 1 ]; then
    warn "No se pudo determinar una única IPv4 LAN. Comprueba la interfaz y HOMELAB_LAN_INTERFACE."
    failed=1
else
    lan_ip=$1
    if ! match=$(LC_ALL=C openssl x509 -in "$cert" -noout -checkip "$lan_ip") ||
        [ "$match" != "IP $lan_ip does match certificate" ]; then
        warn "La IP LAN actual ($lan_ip) no coincide con el certificado. Emite uno para esta IP y vuelve a ejecutar el instalador."
        failed=1
    fi
fi

if ! openssl x509 -in "$cert" -noout -checkend 0 >/dev/null; then
    warn "El certificado LAN está caducado ($expiry). Renuévalo y vuelve a ejecutar el instalador."
    failed=1
elif ! openssl x509 -in "$cert" -noout -checkend 2592000 >/dev/null; then
    warn "El certificado LAN caduca en menos de 30 días ($expiry). Programa su renovación."
    failed=1
fi

exit "$failed"
