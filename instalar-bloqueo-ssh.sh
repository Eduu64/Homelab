#!/bin/sh
# Aplica también en el cortafuegos del servidor (nftables) los bloqueos de
# CrowdSec, para cortar ataques a SSH. Usa el paquete oficial de Debian, se
# conecta solo a la API local de CrowdSec (10.213.118.2) y no envía nada fuera.
set -eu
cd "$(dirname "$0")"
test -s private-access/crowdsec-firewall-key || { echo "Ejecuta antes ./install.sh" >&2; exit 2; }
docker compose ps --status running crowdsec | grep -q crowdsec || { echo "CrowdSec no está en marcha" >&2; exit 2; }
sudo apt-get update
sudo apt-get install -y --no-install-recommends crowdsec-firewall-bouncer nftables
key=$(tr -d '[:space:]' < private-access/crowdsec-firewall-key)
sudo install -d -m 0755 /etc/crowdsec/bouncers
# El fichero .local se combina con la configuración del paquete y sobrevive a sus actualizaciones.
printf 'mode: nftables\nlog_mode: stdout\napi_url: http://10.213.118.2:8080/\napi_key: %s\nupdate_frequency: 10s\n' "$key" |
 sudo tee /etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml.local >/dev/null
sudo chmod 0600 /etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml.local
# Por si el paquete arrastró el agente de CrowdSec del sistema: no lo queremos.
if systemctl list-unit-files crowdsec.service >/dev/null 2>&1; then
 sudo systemctl disable --now crowdsec.service 2>/dev/null || true
fi
# El paquete de Debian no avisa a systemd al arrancar: con Type=notify caduca el arranque.
sudo install -d -m 0755 /etc/systemd/system/crowdsec-firewall-bouncer.service.d
printf '[Service]\nType=simple\n' |
 sudo tee /etc/systemd/system/crowdsec-firewall-bouncer.service.d/homelab.conf >/dev/null
sudo systemctl daemon-reload
sudo systemctl enable crowdsec-firewall-bouncer.service
sudo systemctl restart crowdsec-firewall-bouncer.service
sleep 3
systemctl is-active crowdsec-firewall-bouncer.service
docker compose exec -T crowdsec cscli bouncers list
