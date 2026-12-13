#!/usr/bin/env python3
"""Measure a per-connection CGN log captured with
    conntrack -E -e NEW -o timestamp
and rewrite it in a compact syslog-like form without the destination
(RFC 6888 REQ-12: a CGN SHOULD NOT log destination addresses or ports).

  logstats.py /tmp/nat-events.log [--sample 3]   -> JSON on stdout
"""
import argparse, json, re

ap = argparse.ArgumentParser()
ap.add_argument("path")
ap.add_argument("--sample", type=int, default=3)
a = ap.parse_args()

raw = open(a.path, "rb").read().decode(errors="replace").splitlines()
raw = [l for l in raw if "[NEW]" in l]
kv = re.compile(r"(\w+)=([^\s]+)")
compact = []
for l in raw:
    ts = l.split("]", 1)[0].lstrip("[").strip()
    proto = l.split()[2]
    pairs = kv.findall(l)
    orig = dict(pairs[:4])             # first tuple: inside source -> destination
    reply = dict(pairs[4:8])           # reply tuple: destination -> public address
    if "src" not in orig or "dst" not in reply:
        continue
    compact.append(f"{ts} NAT44 {proto} {orig['src']}:{orig.get('sport', '-')} -> "
                   f"{reply['dst']}:{reply.get('dport', '-')}")

raw_bytes = sum(len(l) + 1 for l in raw)
compact_bytes = sum(len(l) + 1 for l in compact)
n = len(raw) or 1
print(json.dumps({
    "events": len(raw),
    "raw_bytes": raw_bytes, "raw_bytes_per_event": round(raw_bytes / n, 1),
    "compact_bytes": compact_bytes, "compact_bytes_per_event": round(compact_bytes / n, 1),
    "raw_sample": raw[:a.sample], "compact_sample": compact[:a.sample],
}))
