#!/usr/bin/env bash
# Experiment 2: port allocation. One public IPv4 shared by everyone, scaled-down
# port budget of 100 ports per block so exhaustion is easy to see.
#   dynamic:       ALL subscribers share one block 1024-1123
#   deterministic: each subscriber has its own block (RFC 7422 idea), e.g.
#                  cpe1 (100.64.0.11) -> 2024-2123, cpe2 (100.64.0.12) -> 2124-2223
# For each mode:
#   step A  a1 opens 150 TCP connections to server:81 and keeps them open
#   step B  b1 (another household) opens 10 connections to the SAME server:81
#   step C  b1 opens 10 connections to a DIFFERENT server (server2:81)
#   step D  a2 (a1's housemate, same CPE) opens 10 connections to server:81
source "$(dirname "$0")/lib.sh"
need_lab
out 20-port-allocation.md "Experiment 2: dynamic shared block vs deterministic per-subscriber blocks"
HOLD=${HOLD:-25}
TABLE=$(mktemp); AFILE=$(mktemp)
for mode in dynamic deterministic; do
  cgn_mode "$mode"
  say "\n## Mode: $mode\n"
  say '```'
  x cgn nft list chain ip cgn postrouting | grep -E 'snat' | grep -E '100\.64\.0\.0/10|100\.64\.0\.1[12] ' | tee -a "$OUT"
  say '```'
  # A runs in the background and keeps its connections open while B, C, D run.
  x a1 python3 /lab/tools/burst.py --target 198.51.100.200:81 --count 150 --hold "$HOLD" --timeout 3 --label "A: a1 x150 -> server:81" > "$AFILE" &
  sleep 6
  B=$(x b1 python3 /lab/tools/burst.py --target 198.51.100.200:81 --count 10 --hold 1 --timeout 3 --label "B: b1 x10 -> server:81")
  C=$(x b1 python3 /lab/tools/burst.py --target 198.51.100.201:81 --count 10 --hold 1 --timeout 3 --label "C: b1 x10 -> server2:81")
  D=$(x a2 python3 /lab/tools/burst.py --target 198.51.100.200:81 --count 10 --hold 1 --timeout 3 --label "D: a2 x10 -> server:81")
  CT=$(x cgn sh -c 'conntrack -C')
  wait
  A=$(head -1 "$AFILE")
  say "Connections tracked on the CGN while A was holding: $CT\n"
  say '```json'
  for j in "$A" "$B" "$C" "$D"; do say "$j"; done
  say '```'
  for j in "$A" "$B" "$C" "$D"; do
    python3 - "$mode" "$j" >> "$TABLE" <<'PY'
import json, sys
m, j = sys.argv[1], json.loads(sys.argv[2])
rng = f"{j['port_min']}-{j['port_max']}" if j['port_min'] else "-"
print(f"| {m} | {j['label']} | {j['ok']} | {j['failed']} | {rng} |")
PY
  done
done
cgn_mode basic
say "\n## Summary table\n"
say "| CGN mode | step | connected | failed | public ports used |"
say "|---|---|---|---|---|"
cat "$TABLE" | tee -a "$OUT"; rm -f "$TABLE" "$AFILE"
echo "Saved to $OUT"
