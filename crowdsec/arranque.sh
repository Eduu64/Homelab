#!/bin/sh
# Arranque mínimo y sin red: no toca el hub ni la API online de CrowdSec.
set -eu
cscli machines add localhost --auto --force >/dev/null
# Un bouncer por clave montada: acceso (web) y, si existe, el cortafuegos del host (SSH).
for file in /run/secrets/bouncer_key_*; do
 [ -s "$file" ] || continue
 name=${file##*/bouncer_key_}
 key=$(tr -d '[:space:]' < "$file")
 cscli bouncers delete "$name" >/dev/null 2>&1 || true
 cscli bouncers add "$name" --key "$key" >/dev/null
done
exec crowdsec -c /etc/crowdsec/config.yaml
