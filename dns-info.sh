#!/bin/sh
set -eu
ipv4=${HOMELAB_LAN_IP:-192.168.1.94}
printf 'HTTP en la LAN, sin DNS ni CA\n'
for entry in Panel:80 Monitor:8088 QUIZES:8080 Drive-PDF:8090 Boletines:3000; do
 name=${entry%:*}
 port=${entry#*:}
 if [ "$port" = 80 ]; then port=''; else port=:$port; fi
 printf '  %s  http://%s%s/\n' "$name" "$ipv4" "$port"
done
