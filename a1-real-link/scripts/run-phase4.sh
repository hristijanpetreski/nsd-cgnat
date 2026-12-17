#!/usr/bin/env bash
# Phase 4 of the A1 CGNAT guide in one run. Run on the PC with the A1 route on,
# from the folder that holds a1cli.py. Takes about 35 minutes.
#   bash run-phase4.sh SERVER_IP   (or SERVER_IP in ../.env)
# Longer TCP timeout run (2 h 5 min):  TCP_WAITS=300,900,1800,3600,7500 bash run-phase4.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# IPs come from the command line, the environment, or ../.env (see .env.example); never hard-coded.
ENV_FILE=${A1_ENV:-$HERE/../.env}
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
SERVER=${1:-${SERVER_IP:-}}
[ -n "$SERVER" ] || { echo "usage: bash $0 SERVER_IP   (or set SERVER_IP in $ENV_FILE)"; exit 1; }
TCP_WAITS=${TCP_WAITS:-300,900,1800}
UDP_WAITS=${UDP_WAITS:-15,30,45,60,90,120,180,240,300}
GAP=${GAP:-1800}   # seconds between port-allocation run 1 and run 2

cd "$HERE"
[ -f a1cli.py ] || { echo "a1cli.py not found in $(pwd)"; exit 1; }
OUT="phase4-$(date +%Y%m%d-%H%M)"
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

step "test 7: mapping and filtering"
{ python3 a1cli.py "$SERVER" mapping; echo; python3 a1cli.py "$SERVER" filtering; } 2>&1 | tee "$OUT/7-mapping-filtering.txt"

step "test 8: port allocation, run 1"
python3 a1cli.py "$SERVER" udp-ports --count 50 2>&1 | tee "$OUT/8-ports-udp-run1.txt"
python3 a1cli.py "$SERVER" tcp-ports --count 50 2>&1 | tee "$OUT/8-ports-tcp-run1.txt"
T_RUN1=$(date +%s)

step "test 9a: UDP idle timeout (about 6 minutes)"
python3 a1cli.py "$SERVER" udp-timeout --waits "$UDP_WAITS" 2>&1 | tee "$OUT/9a-udp-timeout.txt"

step "test 10: latency and throughput"
{
  echo "--- ping $SERVER"; ping -c 50 -i 0.5 "$SERVER" | tail -3
  echo "--- ping 1.1.1.1"; ping -c 50 -i 0.5 1.1.1.1 | tail -3
  if command -v iperf3 >/dev/null; then
    echo "--- iperf3 upload (PC to server)";   iperf3 -c "$SERVER" -t 10 || echo "iperf3 failed (is iperf3 -s running on the server?)"
    echo "--- iperf3 download (server to PC)"; iperf3 -c "$SERVER" -t 10 -R || echo "iperf3 failed"
  else
    echo "iperf3 not installed on this PC (sudo pacman -S iperf3), skipped"
  fi
} 2>&1 | tee "$OUT/10-latency-throughput.txt"

WAIT=$(( T_RUN1 + GAP - $(date +%s) ))
if [ "$WAIT" -gt 0 ]; then step "waiting $((WAIT / 60)) min before port allocation run 2"; sleep "$WAIT"; fi

step "test 8: port allocation, run 2"
python3 a1cli.py "$SERVER" udp-ports --count 50 2>&1 | tee "$OUT/8-ports-udp-run2.txt"
python3 a1cli.py "$SERVER" tcp-ports --count 50 2>&1 | tee "$OUT/8-ports-tcp-run2.txt"

step "waiting for test 9b to finish"
wait "$TCP_PID"
cat "$OUT/9b-tcp-timeout.txt"

for f in "$OUT"/[0-9]*.txt; do echo "##### $(basename "$f")"; cat "$f"; echo; done > "$OUT/ALL.txt"
step "done in $(( ($(date +%s) - T0) / 60 )) min. Send me $(pwd)/$OUT/ALL.txt"
