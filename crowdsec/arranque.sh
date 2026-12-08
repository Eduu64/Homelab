#!/bin/sh
# Arranque mínimo y sin red: no toca el hub ni la API online de CrowdSec.
set -eu
cscli machines add localhost --auto --force >/dev/null
key=$(tr -d '[:space:]' < /run/secrets/bouncer_key_acceso)
cscli bouncers delete acceso >/dev/null 2>&1 || true
cscli bouncers add acceso --key "$key" >/dev/null
exec crowdsec -c /etc/crowdsec/config.yaml
