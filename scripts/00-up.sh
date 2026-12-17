#!/usr/bin/env bash
# Build the lab image and start stages 1-4 (the IPv4 part of the lab).
source "$(dirname "$0")/lib.sh"

echo "== Docker versions"
docker version --format 'Engine {{.Server.Version}} (client {{.Client.Version}})'
docker compose version

echo "== Building image cgnat-lab:1 (Debian + nftables, conntrack, python3, tayga ...)"
docker build -t cgnat-lab:1 --label lab=cgnat-lab image/

echo "== Starting containers"
docker compose up -d

echo "== Waiting for every node to report 'ready'"
for i in $(seq 1 30); do
  n=$(docker compose logs 2>/dev/null | grep -c 'ready' || true)
  [ "$n" -ge 10 ] && break
  sleep 1
done
docker compose logs --no-log-prefix 2>/dev/null | grep -E 'ready|mode' | sort
docker compose ps --format 'table {{.Service}}\t{{.State}}'

bash "$LAB_DIR/scripts/check-isolation.sh"
