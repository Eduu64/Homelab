#!/bin/sh
set -eu
cd "$(dirname "$0")"
case "${1:-}" in init|issue|renew) ;; *) echo 'Uso: ./pki.sh init|issue|renew'; exit 2;; esac
umask 077
mkdir -p private-pki tls
chmod 700 private-pki tls
docker build -t homelab-pki:local pki
docker run --rm -it --network none --user "$(id -u):$(id -g)" -v "$PWD/private-pki:/ca" -v "$PWD/tls:/out" homelab-pki:local "$1"
