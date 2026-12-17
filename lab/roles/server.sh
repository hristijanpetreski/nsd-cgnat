#!/bin/sh
# "Internet" server. Arg 1: its name, arg 2: the other server's IP (for NAT filtering tests).
. /lab/lib.sh
drop_docker_default
log "server ready"
exec python3 -u /lab/tools/labsrv.py --name "$1" --http 80 --hold 81 --udp 3478 --udp 3479 --peer "$2"
