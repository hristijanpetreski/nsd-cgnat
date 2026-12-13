#!/usr/bin/env bash
# Experiment 3a: inbound reachability / port forwarding.
# c1 has its own public IPv4 (198.51.100.13), cpe3 forwards 8080 -> c1.
# a1 is behind CGN, cpe1 forwards 8080 -> a1 just the same, but the CPE's WAN address
# is 100.64.0.11, which nobody on the internet can route to.
source "$(dirname "$0")/lib.sh"
need_lab
cgn_mode basic
x cgn sh /lab/roles/cgn-portfwd.sh off >/dev/null
out 30-inbound.md "Experiment 3a: inbound connections and port forwarding"

# Web servers on the two subscriber machines (stopped at the end).
x c1 sh -c 'pkill -f "[l]absrv.py --name c1" || true'; x a1 sh -c 'pkill -f "[l]absrv.py --name a1" || true'
docker compose exec -d c1 python3 /lab/tools/labsrv.py --name c1 --http 8080
docker compose exec -d a1 python3 /lab/tools/labsrv.py --name a1 --http 8080
sleep 1

C='curl -s -S --max-time 4'
run "1. Internet -> c1 via its router's public IP (single NAT + port forward)" server $C http://198.51.100.13:8080/
run "2. Internet -> a1 via the CGN's public IP (no mapping exists on the CGN)" server $C http://198.51.100.254:8080/
run "3. Internet -> a1 via cpe1's WAN address 100.64.0.11 (RFC 6598 space is not routed)" server $C http://100.64.0.11:8080/
run "4. Why test 2 failed: the CGN answers for its own address with a reset" server python3 /lab/tools/tcpcheck.py 198.51.100.254 8080
run "   Why test 3 failed: the internet has no route to 100.64.0.0/10" server python3 /lab/tools/tcpcheck.py 100.64.0.11 8080
run "   the server's routing table" server ip route
x cgn sh /lab/roles/cgn-portfwd.sh on
run "5. Same as 2, after the OPERATOR adds a static forward 198.51.100.254:20080 -> 100.64.0.11:8080" server $C http://198.51.100.254:20080/
run "   the forward rule on the CGN" cgn nft list table ip cgnfwd
x cgn sh /lab/roles/cgn-portfwd.sh off >/dev/null

ok() { grep -q 'client=' <<<"$1" && echo "reached" || echo "failed"; }
r1=$(x server $C http://198.51.100.13:8080/ 2>&1 || true)
r2=$(x server $C http://198.51.100.254:8080/ 2>&1 || true)
r3=$(x server $C http://100.64.0.11:8080/ 2>&1 || true)
x cgn sh /lab/roles/cgn-portfwd.sh on >/dev/null
r5=$(x server $C http://198.51.100.254:20080/ 2>&1 || true)
x cgn sh /lab/roles/cgn-portfwd.sh off >/dev/null
say "\n## Summary table\n"
say "| test | target | needs | result |"
say "|---|---|---|---|"
say "| 1 | c1 via 198.51.100.13:8080 | subscriber's own forward on cpe3 | $(ok "$r1") |"
say "| 2 | a1 via 198.51.100.254:8080 | subscriber's own forward on cpe1 | $(ok "$r2"): $(x server python3 /lab/tools/tcpcheck.py 198.51.100.254 8080 | cut -d" " -f2-) |"
say "| 3 | a1 via 100.64.0.11:8080 | route to shared address space | $(ok "$r3"): $(x server python3 /lab/tools/tcpcheck.py 100.64.0.11 8080 | cut -d" " -f2-) |"
say "| 5 | a1 via 198.51.100.254:20080 | forward on cpe1 + operator's forward on the CGN | $(ok "$r5") |"

x c1 sh -c 'pkill -f "[l]absrv.py --name c1" || true'
x a1 sh -c 'pkill -f "[l]absrv.py --name a1" || true'
echo "Saved to $OUT"
