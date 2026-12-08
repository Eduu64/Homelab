# CrowdSec sin conexión: los escenarios se instalan al construir la imagen
# (./install.sh) y el contenedor arranca sin salida a internet ni nube.
# Se quita crowdsecurity/whitelists: exime a todas las IPs privadas y aquí
# todos los clientes son de la LAN; la lista propia solo exime el relé VPN.
ARG CROWDSEC_IMAGE=crowdsecurity/crowdsec:v1.8.3@sha256:37c8e8120838a18e1e27e1cd175764018143121972f3934ae801129fcc3c3c42
FROM ${CROWDSEC_IMAGE}
RUN cp -a /staging/etc/crowdsec /etc/ \
 && mkdir -p /var/lib/crowdsec && cp -a /staging/var/lib/crowdsec/data /var/lib/crowdsec/ \
 && cscli hub update \
 && cscli collections install crowdsecurity/nginx crowdsecurity/modsecurity crowdsecurity/base-http-scenarios crowdsecurity/http-cve \
 && cscli parsers install crowdsecurity/syslog-logs \
 && cscli parsers remove crowdsecurity/whitelists --force \
 && rm -f /etc/crowdsec/parsers/s02-enrich/whitelists.yaml \
 && yq -i 'del(.api.server.online_client) | .api.server.listen_uri = "0.0.0.0:8080" | .common.log_media = "stdout"' /etc/crowdsec/config.yaml
COPY acquis.yaml /etc/crowdsec/acquis.yaml
COPY homelab-whitelist.yaml /etc/crowdsec/parsers/s02-enrich/homelab-whitelist.yaml
COPY homelab-totp.yaml /etc/crowdsec/scenarios/homelab-totp.yaml
COPY --chmod=0755 arranque.sh /usr/local/bin/homelab-crowdsec
ENTRYPOINT ["/usr/local/bin/homelab-crowdsec"]
