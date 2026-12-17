#!/bin/sh
# Home router (CPE): NAT #1 of NAT444.
#   $1 LAN prefix   (e.g. 192.168.1.)
#   $2 WAN prefix   (e.g. 100.64.0.)
#   $3 upstream gateway on the WAN side, or "-" if the WAN subnet is all we need
#   $4 optional port forward "WANPORT=LANIP:LANPORT" (e.g. 8080=192.168.1.10:8080)
. /lab/lib.sh
LAN_IF=$(ifname_for "$1")
WAN_IF=$(ifname_for "$2")
UPSTREAM="$3"
FWD="${4:-}"

drop_docker_default
if [ "$UPSTREAM" != "-" ]; then ip route add default via "$UPSTREAM"; fi

DNAT_RULE=""
if [ -n "$FWD" ]; then
  WAN_PORT=${FWD%%=*}
  DST=${FWD#*=}
  DNAT_RULE="iifname \"$WAN_IF\" tcp dport $WAN_PORT dnat to $DST"
fi

nft -f - <<NFT
flush ruleset
table ip cpe {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    $DNAT_RULE
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "$WAN_IF" masquerade
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "$LAN_IF" oifname "$WAN_IF" accept
    ct status dnat accept
  }
}
NFT
log "CPE ready: LAN=$LAN_IF WAN=$WAN_IF upstream=$UPSTREAM forward=${FWD:-none}"
exec sleep infinity
