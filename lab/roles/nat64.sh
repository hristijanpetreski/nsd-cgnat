#!/bin/sh
# Stateless NAT64 (tayga, RFC 7915 translation) + NAT44 = stateful NAT64 behaviour.
#   IPv6 client  --(dst 64:ff9b::/96)-->  tayga  --(src from pool 192.168.255.0/24)-->
#   nftables masquerade --> 198.51.100.64 --> IPv4 server
. /lab/lib.sh
INET=$(ifname_for 198.51.100.)
drop_docker_default
mkdir -p /var/lib/tayga
tayga --config /lab/nat64/tayga.conf --mktun
ip link set nat64 up
ip addr add 198.51.100.64 dev nat64        # router's own IPv4, reused on the tun (tayga docs pattern)
ip addr add fd00:64::254 dev nat64          # router's own IPv6, reused on the tun
ip route add 192.168.255.0/24 dev nat64     # tayga's dynamic IPv4 pool
ip route add 64:ff9b::/96 dev nat64         # RFC 6052 well-known prefix
nft -f - <<NFT
flush ruleset
table ip nat64 {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr 192.168.255.0/24 oifname "$INET" masquerade
  }
}
NFT
log "NAT64 ready (tayga + masquerade via $INET)"
exec tayga --config /lab/nat64/tayga.conf --nodetach
