#!/usr/bin/env bash
# Experiment 3b: NAT mapping and filtering behaviour (RFC 4787 sections 4.1 and 5),
# measured the way RFC 5780 does it: one UDP socket talks to two servers / two ports.
# Vantage points: c1 (single home NAT), cpe1 (the CGN alone), a1 (home NAT + CGN).
# CGN modes: basic (port kept), deterministic (per-subscriber block), random (fully-random ports).
source "$(dirname "$0")/lib.sh"
need_lab
out 31-nat-behaviour.md "Experiment 3b: NAT mapping and filtering behaviour"
TABLE=$(mktemp)
probe() { # mode svc label
  local m f
  m=$(x "$2" python3 /lab/tools/natprobe.py mapping)
  f=$(x "$2" python3 /lab/tools/natprobe.py filtering)
  say "\n### $3, CGN mode $1\n"; say '```json'; say "$m"; say "$f"; say '```'
  python3 - "$1" "$3" "$m" "$f" >> "$TABLE" <<'PY'
import json, sys
mode, label, m, f = sys.argv[1], sys.argv[2], json.loads(sys.argv[3]), json.loads(sys.argv[4])
maps = ", ".join((r["mapped"] or "none").split(":")[-1] for r in m["results"])
print(f"| {label} | {mode} | {maps} | {m['verdict']} | {f['verdict']} |")
PY
}
for mode in basic deterministic random; do
  cgn_mode "$mode"
  [ "$mode" = basic ] && probe "n/a" c1 "c1 (home NAT only)"
  probe "$mode" cpe1 "cpe1 (CGN only)"
  probe "$mode" a1 "a1 (home NAT + CGN)"
done
cgn_mode basic
say "\n## Summary table\n"
say "Mapped ports are what server:3478, server:3479 and server2:3478 saw from ONE client socket.\n"
say "| vantage point | CGN mode | public ports seen | mapping (RFC 4787 4.1) | filtering (RFC 4787 5) |"
say "|---|---|---|---|---|"
cat "$TABLE" | tee -a "$OUT"; rm -f "$TABLE"
echo "Saved to $OUT"
