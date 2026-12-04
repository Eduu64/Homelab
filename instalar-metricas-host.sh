#!/bin/sh
set -eu
cd "$(dirname "$0")"
sudo install -D -m 0644 observabilidad/docker_metrics.py /usr/local/libexec/homelab-docker-metrics.py
sudo install -m 0644 observabilidad/host/homelab-docker-metrics.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable homelab-docker-metrics.service
sudo systemctl restart homelab-docker-metrics.service
sudo systemctl is-active --quiet homelab-docker-metrics.service
