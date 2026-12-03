#!/bin/sh
set -eu
cd "$(dirname "$0")"
ip_lan=${1:-${HOMELAB_LAN_IP:-}}
if [ -z "$ip_lan" ]; then
 ip_lan=$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1);exit}}')
fi
: "${ip_lan:?Indica la IPv4 LAN}"
umask 077
mkdir -p private-access/tls
mkcert -cert-file private-access/tls/server.crt -key-file private-access/tls/server.key "$ip_lan"
openssl x509 -in private-access/tls/server.crt -noout -checkip "$ip_lan"
printf 'Raíz pública para los clientes: %s/rootCA.pem\n' "$(mkcert -CAROOT)"
printf 'Reejecuta ./install.sh con el modo que utilizas para aplicar el certificado.\n'
