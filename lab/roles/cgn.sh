#!/bin/sh
# Carrier-grade NAT: NAT #2 of NAT444. Starts in "basic" mode.
. /lab/lib.sh
drop_docker_default
sh /lab/roles/cgn-mode.sh basic
log "CGN ready"
exec sleep infinity
