#!/bin/sh
# Static port forward on the CGN, the kind the operator has to configure for you
# (RFC 6888 REQ-9 asks for a protocol such as PCP, RFC 6887, so subscribers can do it):
#   198.51.100.254:20080  ->  cpe1 (100.64.0.11):8080  ->  a1 (192.168.1.10):8080
#
#   cgn-portfwd.sh on        forward only from the internet side
#   cgn-portfwd.sh hairpin   also from other subscribers of the same CGN (hairpinning):
#                            they see the CGN's public address as the source,
#                            the "external source IP address and port" behaviour of RFC 4787 REQ-9
#   cgn-portfwd.sh off
. /lab/lib.sh
ACC=$(ifname_for 100.64.0.)
INET=$(ifname_for 198.51.100.)
PUB=198.51.100.254
MODE="${1:?on|hairpin|off}"
nft delete table ip cgnfwd 2>/dev/null || true
[ "$MODE" = off ] && { log "CGN port forward OFF"; exit 0; }
HP_DNAT=""; HP_SNAT=""
if [ "$MODE" = hairpin ]; then
  HP_DNAT="iifname \"$ACC\" ip daddr $PUB tcp dport 20080 dnat to 100.64.0.11:8080"
  HP_SNAT="iifname \"$ACC\" oifname \"$ACC\" ct status dnat snat to $PUB"
fi
nft -f - <<NFT
table ip cgnfwd {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "$INET" ip daddr $PUB tcp dport 20080 dnat to 100.64.0.11:8080
    $HP_DNAT
  }
  chain postrouting {
    type nat hook postrouting priority srcnat - 1; policy accept;
    $HP_SNAT
  }
}
NFT
log "CGN port forward $PUB:20080 -> 100.64.0.11:8080 ($MODE)"
