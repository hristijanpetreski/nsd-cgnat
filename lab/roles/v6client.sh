#!/bin/sh
# IPv6-only client. Uses the DNS64 server and sends fd00:6464::/96 to the NAT64 box.
. /lab/lib.sh
drop_docker_default
ip -6 route add default via fd00:64::254
echo "nameserver fd00:64::53" > /etc/resolv.conf
log "IPv6-only client ready"
exec sleep infinity
