#!/usr/bin/env bash
# Experiment 3c: hairpinning (RFC 4787 section 6). Two subscribers of the SAME CGN
# try to reach each other through the CGN's public address.
source "$(dirname "$0")/lib.sh"
need_lab
cgn_mode basic
x cgn sh /lab/roles/cgn-portfwd.sh off >/dev/null
out 32-hairpin.md "Experiment 3c: hairpinning"
TMP=$(mktemp)

say "## Part 1: UDP, a mapping that b1 opened itself (the peer-to-peer case)\n"
x b1 python3 /lab/tools/natprobe.py listen --seconds 8 > "$TMP" &
sleep 2
MAPPED=$(head -1 "$TMP" | python3 -c 'import json,sys; print(json.load(sys.stdin)["mapped"])')
say "b1's public mapping, learned from the server: $MAPPED\n"
run "a1 (same CGN) sends 3 packets to b1's public mapping" a1 python3 /lab/tools/natprobe.py send --to "$MAPPED"
run "c1 (outside the CGN) sends 3 packets to the same mapping" c1 python3 /lab/tools/natprobe.py send --to "$MAPPED"
wait
say "\nWhat b1 received (the first line is its own mapping reply from the server):\n"
say '```json'; cat "$TMP" | tee -a "$OUT"; say '```'
FROM_A1=$(grep -c 'hello-.* from a1' "$TMP" || true)
FROM_C1=$(grep -c 'hello-.* from c1' "$TMP" || true)
run "Where a1's packets ended up on the CGN (addressed to its own public IP)" cgn sh -c 'conntrack -L -p udp --orig-dst 198.51.100.254 2>/dev/null'

say "\n## Part 2: TCP, a static forward 198.51.100.254:20080 -> a1:8080 on the CGN\n"
x a1 sh -c 'pkill -f "[l]absrv.py --name a1" || true'
docker compose exec -d a1 python3 /lab/tools/labsrv.py --name a1 --http 8080
sleep 1
C='curl -s -S --max-time 4 http://198.51.100.254:20080/'
x cgn sh /lab/roles/cgn-portfwd.sh on >/dev/null
run "Forward without hairpin support: from the internet" server $C
run "Forward without hairpin support: from b1 (same CGN)" b1 $C
R_ON_B1=$(x b1 $C 2>&1 || true)
x cgn sh /lab/roles/cgn-portfwd.sh hairpin >/dev/null
run "Forward WITH hairpin support: from b1 (same CGN)" b1 $C
R_HP_B1=$(x b1 $C 2>&1 || true)
run "   hairpin rules on the CGN" cgn nft list table ip cgnfwd
x cgn sh /lab/roles/cgn-portfwd.sh off >/dev/null
x a1 sh -c 'pkill -f "[l]absrv.py --name a1" || true'

ok() { grep -q 'client=' <<<"$1" && echo "reached, a1 saw $(sed -n 's/.*client=\([^ ]*\).*/\1/p' <<<"$1")" || echo "failed"; }
say "\n## Summary table\n"
say "| case | sender | result |"
say "|---|---|---|"
say "| UDP to b1's dynamic mapping $MAPPED | a1 (same CGN) | $([ "$FROM_A1" -gt 0 ] && echo "received ($FROM_A1/3)" || echo "not received (0/3)") |"
say "| UDP to b1's dynamic mapping $MAPPED | c1 (outside, never contacted by b1) | $([ "$FROM_C1" -gt 0 ] && echo "received ($FROM_C1/3)" || echo "not received (0/3)") |"
say "| TCP to static forward, CGN without hairpin rules | b1 (same CGN) | $(ok "$R_ON_B1") |"
say "| TCP to static forward, CGN with hairpin rules | b1 (same CGN) | $(ok "$R_HP_B1") |"
rm -f "$TMP"
echo "Saved to $OUT"
