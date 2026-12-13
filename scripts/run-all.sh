#!/usr/bin/env bash
# Run every IPv4 experiment in order (the lab must be up: bash scripts/00-up.sh).
# Experiment 5 (NAT64) needs IPv6 support in Docker, so it is opt-in: run-all.sh --with-nat64
set -euo pipefail
D="$(dirname "$0")"
for s in check-isolation 10-translation 20-port-allocation 30-inbound 31-nat-behaviour 32-hairpin 40-logging; do
  echo; echo "################ $s"; bash "$D/$s.sh"
done
[ "${1:-}" = "--with-nat64" ] && { echo; echo "################ 50-nat64"; bash "$D/50-nat64.sh"; }
echo; echo "All results are in results/*.md"
