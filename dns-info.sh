#!/bin/sh
set -eu
# Selección de interfaz mediante ruta; no envía paquetes.
ipv4=$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<NF;i++) if($i=="src") {print $(i+1);exit}}')
[ -n "$ipv4" ] || { echo 'No se encontró IP LAN'; exit 1; }
printf 'IP detectada: %s\nHostname: %s\n' "$ipv4" "$(hostname)"
printf '\nRegistros A para router o línea hosts (no modifica DNS):\n'
for name in home monitor quizes drive boletines; do printf '%s %s.home.arpa\n' "$ipv4" "$name"; done
printf '\nSi hay varias interfaces, comprueba la IP con ip -br addr.\n'
