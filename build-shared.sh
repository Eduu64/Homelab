#!/bin/sh
set -eu
cd "$(dirname "$0")"
docker build -t homelab/tinyproxy:1 shared-images/tinyproxy
