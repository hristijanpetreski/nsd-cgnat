#!/bin/sh
# Helpers shared by the role scripts. Runs inside the containers.
set -eu

# Print the interface that holds an IPv4 address starting with $1 (e.g. "100.64.0.").
# Docker does not guarantee eth0/eth1 order on multi-network containers, so we look it up.
ifname_for() {
  ip -o -4 addr show | awk -v p="$1" 'index($4, p) == 1 { sub(/@.*/, "", $2); print $2; exit }'
}

# Same for IPv6 (e.g. "fd00:64::").
ifname_for6() {
  ip -o -6 addr show | awk -v p="$1" 'index($4, p) == 1 { sub(/@.*/, "", $2); print $2; exit }'
}

log() { echo "[$(hostname)] $*"; }

# Docker gives each container a default route via the host bridge (x.x.x.1).
# The lab must never use it, so every role removes it first.
drop_docker_default() {
  ip route del default 2>/dev/null || true
  ip -6 route del default 2>/dev/null || true
}
