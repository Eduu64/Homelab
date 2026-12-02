#!/bin/sh
set -eu
for pair in monitor:111 quizes:112 drive:113 boletines:114 latex:115 calculo:116; do
 n=${pair%:*}; s=${pair#*:}
 if ! docker network inspect "homelab_$n" >/dev/null 2>&1; then
 docker network create --internal --subnet "10.213.$s.0/24" "homelab_$n"
 fi
 [ "$(docker network inspect -f '{{.Internal}}' "homelab_$n")" = true ] || exit 1
 [ "$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "homelab_$n")" = "10.213.$s.0/24" ] || exit 1
done
