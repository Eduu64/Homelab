#!/bin/sh
set -eu
cd "$(dirname "$0")"
sudo install -D -m 0644 observabilidad/host/homelab-poweroff.py /usr/local/libexec/homelab-poweroff.py
sudo install -m 0644 observabilidad/host/*.socket observabilidad/host/*.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-poweroff.socket
sudo systemctl is-active homelab-poweroff.socket
