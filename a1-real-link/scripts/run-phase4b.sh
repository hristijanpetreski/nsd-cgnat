#!/usr/bin/env bash
# Phase 4, second session: only what is still missing. Run on the PC with the A1 route on,
# from the folder that holds a1cli.py. Takes about 2 h 5 min (the TCP timeout test).
#   bash run-phase4b.sh SERVER_IP   (or SERVER_IP in ../.env)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# IPs come from the command line, the environment, or ../.env (see .env.example); never hard-coded.
ENV_FILE=${A1_ENV:-$HERE/../.env}
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
SERVER=${1:-${SERVER_IP:-}}
[ -n "$SERVER" ] || { echo "usage: bash $0 SERVER_IP   (or set SERVER_IP in $ENV_FILE)"; exit 1; }
TCP_WAITS=${TCP_WAITS:-300,900,1800,3600,7500}

cd "$HERE"
[ -f a1cli.py ] || { echo "a1cli.py not found in $(pwd)"; exit 1; }
OUT="phase4b-$(date +%Y%m%d-%H%M)"
mkdir -p "$OUT"
step() { echo; echo "=== $(date +%H:%M:%S) $*" | tee -a "$OUT/progress.log"; }

step "check: what the server sees"
SEEN=$(curl -4 -s -m 10 "http://$SERVER:8080") || { echo "cannot reach $SERVER:8080, stopping"; exit 1; }
echo "server sees this PC as $SEEN" | tee "$OUT/00-check.txt"
if [ -n "${A1_PUBLIC_IP:-}" ] && [ "${SEEN%:*}" != "$A1_PUBLIC_IP" ]; then
  echo "warning: the server sees ${SEEN%:*}, not A1_PUBLIC_IP from .env. Is the A1 route on? (The ISP can also change your public IP.)"
fi

step "test 9b: TCP idle timeout in the background (waits $TCP_WAITS s)"
python3 a1cli.py "$SERVER" tcp-timeout --waits "$TCP_WAITS" > "$OUT/9b-tcp-timeout.txt" 2>&1 &
TCP_PID=$!
T0=$(date +%s)

step "test 7 again: mapping (a1cli, then stunclient right after, to settle EIM vs symmetric)"
{
  for i in 1 2 3; do echo "--- a1cli mapping, try $i"; python3 a1cli.py "$SERVER" mapping; done
  if command -v stunclient >/dev/null; then
    for i in 1 2; do echo "--- stunclient full, try $i"; stunclient --mode full stunserver2025.stunprotocol.org; done
  else
    echo "stunclient not installed, skipped"
  fi
} 2>&1 | tee "$OUT/7-mapping-recheck.txt"

step "test 8: port allocation, run 2"
python3 a1cli.py "$SERVER" udp-ports --count 50 2>&1 | tee "$OUT/8-ports-udp-run2.txt"
python3 a1cli.py "$SERVER" tcp-ports --count 50 2>&1 | tee "$OUT/8-ports-tcp-run2.txt"

step "test 10: throughput"
{
  if command -v iperf3 >/dev/null; then
    echo "--- iperf3 upload (PC to server)";   iperf3 -c "$SERVER" -t 10 || echo "iperf3 failed (is iperf3 -s running on the server?)"
    echo "--- iperf3 download (server to PC)"; iperf3 -c "$SERVER" -t 10 -R || echo "iperf3 failed"
  else
    echo "iperf3 not installed on this PC (sudo pacman -S iperf3), skipped"
  fi
} 2>&1 | tee "$OUT/10-throughput.txt"

step "waiting for test 9b to finish (about $(( (T0 + ${TCP_WAITS##*,} + 30 - $(date +%s)) / 60 )) min left)"
wait "$TCP_PID"
cat "$OUT/9b-tcp-timeout.txt"

for f in "$OUT"/[0-9]*.txt; do echo "##### $(basename "$f")"; cat "$f"; echo; done > "$OUT/ALL.txt"
step "done in $(( ($(date +%s) - T0) / 60 )) min. Send me $(pwd)/$OUT/ALL.txt"
