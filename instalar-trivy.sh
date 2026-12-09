#!/bin/sh
# Programa el análisis semanal de imágenes (domingo 18:00, o al siguiente arranque si estaba apagado) y lanza uno ahora.
set -eu
cd "$(dirname "$0")"
dir=$(pwd)
case "$dir" in *[!A-Za-z0-9/._-]*) echo "Ruta no admitida para systemd: $dir" >&2; exit 2 ;; esac
sed "s#@HOMELAB_DIR@#$dir#" trivy/homelab-trivy.service | sudo tee /etc/systemd/system/homelab-trivy.service >/dev/null
sudo install -m 0644 trivy/homelab-trivy.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-trivy.timer
systemctl list-timers homelab-trivy.timer --no-pager
if [ "${1:-}" != --sin-analisis ]; then
 echo "Descarga inicial de la base (~3 GB) y primer análisis…"
 sudo ./escanear-imagenes.sh --actualizar
fi
