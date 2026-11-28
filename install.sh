#!/bin/sh
set -eu
cd "$(dirname "$0")"
sh ./networks.sh
mkdir -p nginx/generated
cat > nginx/generated/default.conf <<'CONF'
server { listen 443 ssl default_server; ssl_reject_handshake on; }
server {
 listen 443 ssl;
 server_name home.home.arpa;
 ssl_certificate /etc/nginx/tls/home.pem;
 ssl_certificate_key /etc/nginx/tls/home.key;
 root /srv/portal;
 location / { try_files $uri $uri/ =404; }
}
CONF
for pair in monitor:8088 quizes:8080 drive:8090 boletines:3000; do
 name=${pair%:*}; port=${pair#*:}
 cat > "nginx/generated/$name.conf" <<CONF
server {
 listen 443 ssl;
 server_name $name.home.arpa;
 ssl_certificate /etc/nginx/tls/$name.pem;
 ssl_certificate_key /etc/nginx/tls/$name.key;
 client_max_body_size 600m;
 location / {
  resolver 127.0.0.11 valid=15s ipv6=off;
  set \$backend "$name:$port";
  proxy_pass http://\$backend;
  proxy_request_buffering off;
  proxy_buffering off;
  proxy_http_version 1.1;
  proxy_set_header Host \$host;
  proxy_set_header X-Forwarded-Host \$host;
  proxy_set_header X-Forwarded-Proto https;
  proxy_set_header X-Forwarded-For \$remote_addr;
  proxy_set_header X-Real-IP \$remote_addr;
  proxy_set_header Upgrade \$http_upgrade;
  proxy_set_header Connection \$connection_upgrade;
  proxy_read_timeout 3600s;
 }
}
CONF
done
for name in home monitor quizes drive boletines; do
 [ -s "tls/$name.pem" ] && [ -s "tls/$name.key" ] || { echo "Faltan certificados de $name"; exit 1; }
done
docker compose config --quiet
docker compose run --rm --no-deps proxy nginx -t
docker compose up -d
docker compose exec -T proxy nginx -s reload
docker compose ps
