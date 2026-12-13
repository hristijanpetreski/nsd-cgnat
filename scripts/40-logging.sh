#!/usr/bin/env bash
# Experiment 4: how much an operator must log to answer "who used 198.51.100.254:PORT
# at time T?" (lawful requests, abuse reports).
#   per-flow logging: one record per new translation, captured on the CGN with conntrack -E
#   deterministic mapping (RFC 7422): the mapping table is the whole record
source "$(dirname "$0")/lib.sh"
need_lab
N=${N:-100}   # short TCP connections per subscriber
M=${M:-50}    # UDP lookups per subscriber (each from a new socket, like DNS)
out 40-logging.md "Experiment 4: logging volume, per-flow vs deterministic"

say "## Part 1: per-flow logging (CGN mode basic)\n"
cgn_mode basic
x cgn sh -c 'pkill -INT -x conntrack 2>/dev/null; rm -f /tmp/nat-events.log' || true
docker compose exec -d cgn sh -c 'conntrack -E -e NEW -o timestamp > /tmp/nat-events.log 2>/dev/null'
sleep 1
run "a1 generates traffic" a1 python3 /lab/tools/workload.py --n "$N" --m "$M"
run "b1 generates traffic" b1 python3 /lab/tools/workload.py --n "$N" --m "$M"
sleep 1
x cgn sh -c 'pkill -INT -x conntrack; sleep 1' || true
STATS=$(x cgn python3 /lab/tools/logstats.py /tmp/nat-events.log --sample 3)
say '```json'; say "$STATS"; say '```'

say "\n## Part 2: deterministic mapping (CGN mode deterministic)\n"
cgn_mode deterministic
run "The complete mapping table for 254 subscribers (first lines)" cgn sh -c 'python3 /lab/tools/detmap.py table | head -4; echo ...'
TBL=$(x cgn sh -c 'python3 /lab/tools/detmap.py table | tail -n +2 | wc -l -c')
TBL_LINES=$(awk '{print $1}' <<<"$TBL"); TBL_BYTES=$(awk '{print $2}' <<<"$TBL")
SEEN=$(x a1 curl -s --max-time 3 http://198.51.100.200/ | sed -n 's/client=\([^ ]*\).*/\1/p')
say "\nThe server logged a visit from $SEEN. Reverse lookup without any per-flow log:\n"
run "Reverse lookup" cgn python3 /lab/tools/detmap.py reverse "${SEEN%:*}" "${SEEN#*:}"
cgn_mode basic

python3 - "$STATS" "$TBL_LINES" "$TBL_BYTES" "$N" "$M" >> "$OUT" <<'PY'
import json, sys
s = json.loads(sys.argv[1]); tl, tb = int(sys.argv[2]), int(sys.argv[3])
n, m = int(sys.argv[4]), int(sys.argv[5])
flows = 2 * (n + m)
day = 33000  # RFC 7422 section 1: ~33,000 connections per household per day
def mb(b): return f"{b/1e6:,.1f} MB"
def tb_(b): return f"{b/1e12:,.1f} TB"
print("\n## Summary table: measured in the lab\n")
print(f"Workload: 2 subscribers x ({n} TCP + {m} UDP) = {flows} new flows.\n")
print("| method | records | bytes | bytes per record |")
print("|---|---|---|---|")
print(f"| per-flow, raw conntrack event | {s['events']} | {s['raw_bytes']:,} | {s['raw_bytes_per_event']} |")
print(f"| per-flow, compact line without destination | {s['events']} | {s['compact_bytes']:,} | {s['compact_bytes_per_event']} |")
print(f"| deterministic mapping table (all 254 subscribers, independent of traffic) | {tl} | {tb:,} | {round(tb/tl,1)} |")
print("\n## Extrapolation (assumption: 33,000 connections per subscriber per day, the figure RFC 7422 section 1 reports)\n")
print("| method | per subscriber per day | 1 million subscribers per 30 days |")
print("|---|---|---|")
for name, bpe in (("per-flow, raw", s["raw_bytes_per_event"]), ("per-flow, compact", s["compact_bytes_per_event"])):
    print(f"| {name} | {mb(bpe*day)} | {tb_(bpe*day*30*1e6)} |")
print(f"| deterministic | 0 (table changes only with configuration) | about {tb/tl*1e6/1e6:,.0f} MB once, for the whole table |")
PY
tail -n 14 "$OUT"
echo "Saved to $OUT"
