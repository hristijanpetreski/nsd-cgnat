#!/usr/bin/env bash
# Experiment 1: two-layer translation (NAT444). CPE NAT, then CGN NAT.
source "$(dirname "$0")/lib.sh"
need_lab
cgn_mode basic
out 10-translation.md "Experiment 1: two-layer translation (NAT444)"

run "Path from a1 to the server: three hops (CPE, CGN, server)" a1 traceroute -n -w 1 -q 1 198.51.100.200
run "Address the server sees for a1 (behind CPE + CGN)" a1 curl -s --max-time 3 http://198.51.100.200/
run "Address the server sees for b1 (other household, same CGN)" b1 curl -s --max-time 3 http://198.51.100.200/
run "Address the server sees for c1 (own public IPv4, single NAT)" c1 curl -s --max-time 3 http://198.51.100.200/

x cpe1 conntrack -F >/dev/null 2>&1 || true; x cgn conntrack -F >/dev/null 2>&1 || true
# Long-lived UDP flow from a1 so both conntrack tables can be shown side by side.
x a1 sh -c 'python3 /lab/tools/natprobe.py mapping >/dev/null' || true
run "Translation #1 on cpe1: 192.168.1.10 -> 100.64.0.11" cpe1 conntrack -L -p udp --orig-src 192.168.1.10
run "Translation #2 on cgn:  100.64.0.11 -> 198.51.100.254" cgn conntrack -L -p udp --orig-src 100.64.0.11
run "The CGN's NAT rule" cgn nft list table ip cgn

a=$(x a1 curl -s --max-time 3 http://198.51.100.200/ | sed -n 's/client=\([^ ]*\).*/\1/p')
b=$(x b1 curl -s --max-time 3 http://198.51.100.200/ | sed -n 's/client=\([^ ]*\).*/\1/p')
c=$(x c1 curl -s --max-time 3 http://198.51.100.200/ | sed -n 's/client=\([^ ]*\).*/\1/p')
say "\n## Summary table\n"
say "| subscriber | private address | after CPE | after CGN (seen by server) | NAT layers |"
say "|---|---|---|---|---|"
say "| a1 | 192.168.1.10 | 100.64.0.11 | $a | 2 |"
say "| b1 | 192.168.2.10 | 100.64.0.12 | $b | 2 |"
say "| c1 | 192.168.3.10 | 198.51.100.13 | $c | 1 |"
echo "Saved to $OUT"
