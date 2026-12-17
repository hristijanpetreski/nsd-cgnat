#!/usr/bin/env bash
# Experiment 5: an IPv6-only client reaches an IPv4-only server through DNS64 + NAT64.
#   v6c (fd00:64::10) asks dns64 for server.lab -> gets fd00:6464::c633:64c8 (= 198.51.100.200)
#   -> nat64 box: tayga translates IPv6 <-> IPv4 (pool 192.168.255.0/24)
#   -> nftables masquerade -> 198.51.100.64 -> server
source "$(dirname "$0")/lib.sh"
need_lab
echo "== Starting the NAT64 part (profile nat64)"
docker compose --profile nat64 up -d nat64 dns64 v6c
for i in $(seq 1 20); do
  docker compose logs nat64 v6c 2>/dev/null | grep -c ready | grep -qx 2 && break; sleep 1
done
docker compose logs --no-log-prefix nat64 v6c 2>/dev/null | tail -n 5
out 50-nat64.md "Experiment 5: IPv6-only client, DNS64 + NAT64"

run "v6c has IPv6 addresses only" v6c ip -br addr
run "v6c's routes (default via the NAT64 box)" v6c ip -6 route
run "v6c's resolver is the DNS64 server" v6c cat /etc/resolv.conf
run "DNS64: server.lab has only an A record, the AAAA is synthesized" v6c dig +short AAAA server.lab
run "   the real A record" v6c dig +short A server.lab
run "ping via NAT64" v6c ping -6 -c 3 -W 2 server.lab
run "HTTP via NAT64: the IPv4 server sees the NAT64 box's IPv4 address" v6c curl -s --max-time 4 http://server.lab/
run "Path: v6c -> nat64 -> server" v6c traceroute -6 -n -w 1 -q 1 server.lab
# tayga writes dynamic.map to disk only every few minutes, so right after start-up the file
# may hold only its comment header; the conntrack entry below shows the pool address anyway.
run "tayga's IPv6 -> IPv4 pool mapping (file is written periodically)" nat64 sh -c 'cat /var/lib/tayga/dynamic.map 2>/dev/null || ls -l /var/lib/tayga'
run "NAT44 after tayga (pool address -> 198.51.100.64)" nat64 conntrack -L -p tcp

AAAA=$(x v6c dig +short AAAA server.lab | head -1)
SEEN=$(x v6c curl -s --max-time 4 http://server.lab/ | sed -n 's/client=\([^ ]*\).*/\1/p')
# pool address = first src= of the NAT44 conntrack entry (the original direction)
POOL=$(x nat64 sh -c "conntrack -L -p tcp 2>/dev/null | sed -n 's/^[^=]*src=\\(192\\.168\\.255\\.[0-9]*\\) .*/\\1/p' | head -1" || true)
say "\n## Summary table\n"
say "| step | address |"
say "|---|---|"
say "| IPv6-only client | fd00:64::10 |"
say "| server.lab, synthesized AAAA (RFC 6052 network-specific prefix) | ${AAAA:-none} |"
say "| client's IPv4 inside tayga (dynamic pool) | ${POOL:-see conntrack output above} |"
say "| what the IPv4 server sees | ${SEEN:-failed} |"
echo "Saved to $OUT"
