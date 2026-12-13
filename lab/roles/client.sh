#!/bin/sh
# Subscriber device (laptop/phone). Arg 1: default gateway (its home router / CPE).
. /lab/lib.sh
GW="$1"
drop_docker_default
ip route add default via "$GW"
log "client ready, default gateway $GW"
exec sleep infinity
