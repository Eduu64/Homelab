FROM debian:trixie-slim
RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends nginx libnginx-mod-http-modsecurity modsecurity-crs && rm -rf /var/lib/apt/lists/*
ARG WAF_MODE=DetectionOnly
COPY modsecurity.conf /etc/nginx/homelab-waf.conf
RUN case "$WAF_MODE" in DetectionOnly|On) ;; *) exit 2 ;; esac \
 && sed -i "s/@MODE@/$WAF_MODE/" /etc/nginx/homelab-waf.conf \
 && mkdir -p /run/nginx
CMD ["nginx", "-g", "daemon off;"]
