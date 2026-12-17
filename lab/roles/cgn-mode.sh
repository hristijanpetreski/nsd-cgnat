#!/bin/sh
# Switch the CGN's translation mode. Run inside the cgn container:
#   cgn-mode.sh basic          one public IP, Linux keeps the source port when it can
#   cgn-mode.sh dynamic        all subscribers share ONE small port block (1024-1123)
#   cgn-mode.sh deterministic  each subscriber gets its own 100-port block (RFC 7422 idea)
#   cgn-mode.sh random         ports chosen at random per connection (symmetric NAT)
# Existing translations are flushed so the new mode applies to every new flow.
. /lab/lib.sh
MODE="${1:?mode}"
ACC=$(ifname_for 100.64.0.)
INET=$(ifname_for 198.51.100.)
PUB=198.51.100.254
INSIDE=100.64.0.0/10

case "$MODE" in
  basic)
    RULES="oifname \"$INET\" ip saddr $INSIDE snat to $PUB" ;;
  dynamic)
    RULES="oifname \"$INET\" ip saddr $INSIDE meta l4proto { tcp, udp } snat to $PUB:1024-1123
    oifname \"$INET\" ip saddr $INSIDE snat to $PUB" ;;
  deterministic)
    RULES="$(python3 /lab/tools/detmap.py nft --oif "$INET")
    oifname \"$INET\" ip saddr $INSIDE snat to $PUB" ;;
  random)
    RULES="oifname \"$INET\" ip saddr $INSIDE snat to $PUB fully-random" ;;
  *) echo "unknown mode: $MODE" >&2; exit 1 ;;
esac

nft -f - <<NFT
table ip cgn
delete table ip cgn
table ip cgn {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    $RULES
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "$ACC" oifname "$INET" accept
    ct status dnat accept
  }
}
NFT
conntrack -F >/dev/null 2>&1 || true
echo "$MODE" > /tmp/cgn-mode
log "CGN mode: $MODE"
