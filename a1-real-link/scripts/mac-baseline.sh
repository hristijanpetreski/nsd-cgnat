#!/bin/bash
# Primary-link baseline (Phase 6) on the MacBook: same tests as A1, through the UDR7 but NOT through A1's CGN.
# Run on the Mac connected to the primary network, at the same time as run-phase4b.sh on the PC.
#   bash mac-baseline.sh SERVER_IP   (or SERVER_IP in ../.env or the environment; about 2 h 5 min; keeps the Mac awake while it runs)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# IPs come from the command line, the environment, or ../.env (see .env.example); never hard-coded.
ENV_FILE=${A1_ENV:-$HERE/../.env}
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
SERVER=${1:-${SERVER_IP:-}}
[ -n "$SERVER" ] || { echo "usage: bash $0 SERVER_IP   (or set SERVER_IP in $ENV_FILE)"; exit 1; }
TCP_WAITS=${TCP_WAITS:-300,900,1800,3600,7500}
UDP_WAITS=${UDP_WAITS:-15,30,45,60,90,120,180,240,300}
DIR="$HOME/a1test-mac"; mkdir -p "$DIR"; cd "$DIR"
cat > a1cli.py <<'PY'
#!/usr/bin/env python3
"""A1 CGNAT test client (run on the PC). Python 3 standard library only.
  a1cli.py SERVER mapping                 one UDP socket -> 4 destinations; same public port = EIM
  a1cli.py SERVER filtering               does a reply from another server port get in?
  a1cli.py SERVER udp-ports [--count 50]  fresh UDP socket per probe; local vs public port
  a1cli.py SERVER tcp-ports [--count 50]  fresh TCP connection per probe; local vs public port
  a1cli.py SERVER udp-timeout --waits 20,30,60
  a1cli.py SERVER tcp-timeout --waits 300,1800,3600
Probes are paced (0.2 s apart) to keep traffic light.
"""
import argparse, os, socket, struct, sys, threading, time

def udp_sock(timeout=3):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 0)); s.settimeout(timeout); return s

def ask(s, dst, msg, tries=3):
    for _ in range(tries):
        s.sendto(msg.encode(), dst)
        try:
            data, src = s.recvfrom(2048); return data.decode(), src
        except socket.timeout:
            continue
    return None, None

def stun(s, host, port, tries=3):
    """RFC 5389 Binding request; returns 'IP:PORT' from XOR-MAPPED-ADDRESS."""
    try: addr = (socket.gethostbyname(host), port)
    except OSError: return None
    for _ in range(tries):
        tid = os.urandom(12)
        s.sendto(struct.pack("!HHI", 1, 0, 0x2112A442) + tid, addr)
        try: data, _ = s.recvfrom(2048)
        except socket.timeout: continue
        i = 20
        while i + 4 <= len(data):
            t, l = struct.unpack("!HH", data[i:i+4]); v = data[i+4:i+4+l]
            if t == 0x0020 and v[1] == 1:
                p = struct.unpack("!H", v[2:4])[0] ^ 0x2112
                ip = socket.inet_ntoa(bytes(a ^ b for a, b in zip(v[4:8], b"\x21\x12\xa4\x42")))
                return f"{ip}:{p}"
            i += 4 + l + (-l % 4)
    return None

def mapping(a):
    s = udp_sock()
    print("local port", s.getsockname()[1])
    res = [("server:5000", ask(s, (a.server, 5000), "who")[0]),
           ("server:5001", ask(s, (a.server, 5001), "who")[0]),
           ("stun.l.google.com:19302", stun(s, "stun.l.google.com", 19302)),
           ("stun.cloudflare.com:3478", stun(s, "stun.cloudflare.com", 3478))]
    for d, m in res: print(f"{d:28} -> {m}")
    got = [m for _, m in res if m]
    if len(got) < 2: print("verdict: not enough replies"); return
    if len(set(got)) == 1: print("verdict: same public IP:port for every destination = endpoint-independent mapping (EIM)")
    elif res[0][1] == res[1][1]: print("verdict: changes per destination IP only = address-dependent mapping")
    else: print("verdict: changes per destination IP:port = address-and-port-dependent mapping ('symmetric')")

def filtering(a):
    for msg, label in (("who", "reply from the same server port (control)"), ("other", "reply from another server port")):
        s = udp_sock(); rep, src = ask(s, (a.server, 5000), msg, tries=2); s.close()
        print(f"{label:45} -> {'RECEIVED from ' + str(src) if rep else 'NOT received'}")
    print("other port NOT received while control received = address-and-port-dependent filtering")
    print("other port received = endpoint-independent or address-dependent filtering (needs a 2nd IP to tell apart)")

def summary(rows):
    pub = [int(m.rsplit(":", 1)[1]) for _, m in rows if m]
    loc = [l for l, m in rows if m]
    ips = sorted({m.rsplit(":", 1)[0] for _, m in rows if m})
    if not pub: print("no replies"); return
    kept = sum(1 for l, m in rows if m and int(m.rsplit(":", 1)[1]) == l)
    d = [b - a for a, b in zip(pub, pub[1:])]
    print(f"replies {len(pub)}/{len(rows)}  public IPs {ips}")
    print(f"public ports min {min(pub)} max {max(pub)} span {max(pub)-min(pub)}  unique {len(set(pub))}")
    print(f"local port kept as public port: {kept}/{len(pub)}")
    print(f"steps between consecutive public ports: {d}")

def udp_ports(a):
    rows = []
    for _ in range(a.count):
        s = udp_sock(); l = s.getsockname()[1]; m, _ = ask(s, (a.server, 5000), "who"); s.close()
        rows.append((l, m)); print(l, "->", m); time.sleep(0.2)
    summary(rows)

def tcp_ports(a):
    rows = []
    for _ in range(a.count):
        m = None
        try:
            s = socket.create_connection((a.server, 8080), timeout=5); l = s.getsockname()[1]
            s.sendall(b"GET / HTTP/1.0\r\n\r\n"); data = b""
            while True:
                c = s.recv(1024)
                if not c: break
                data += c
            s.close(); m = data.split(b"\r\n\r\n", 1)[1].decode().strip()
        except Exception as e:
            l = 0; print("error", e)
        rows.append((l, m)); print(l, "->", m); time.sleep(0.2)
    summary(rows)

def udp_one(a, n, out):
    s = udp_sock(5)
    r1, _ = ask(s, (a.server, 5000), f"hold {n}")
    time.sleep(3)  # second exchange so the router treats it as a two-way flow
    r2, _ = ask(s, (a.server, 5000), f"hold {n}")
    if not (r1 and r2): out[n] = "no ack (server unreachable?)"; return
    t0 = time.time(); end = t0 + n + 15
    while True:
        s.settimeout(max(0.1, end - time.time()))
        try:
            data, _ = s.recvfrom(2048)
        except socket.timeout:
            out[n] = "EXPIRED (late reply never arrived)"; return
        if data.startswith(b"late"):
            out[n] = f"ALIVE (late reply after {time.time()-t0:.0f}s idle)"; return

def tcp_one(a, n, out):
    try:
        s = socket.create_connection((a.server, 8081), timeout=10)
        s.sendall(f"{n}\n".encode()); s.settimeout(n + 30)
        data = s.recv(1024)
        out[n] = "ALIVE" if data.startswith(b"late") else f"closed without data ({data!r})"
    except socket.timeout: out[n] = "EXPIRED (no data, no reset)"
    except Exception as e: out[n] = f"EXPIRED/RESET ({e.__class__.__name__}: {e})"

def timeouts(a, fn):
    waits = [int(x) for x in a.waits.split(",")]; out = {}
    print(f"started {time.strftime('%H:%M:%S')}, longest wait {max(waits)}s; results appear when all finish")
    ts = [threading.Thread(target=fn, args=(a, n, out)) for n in waits]
    for t in ts: t.start(); time.sleep(0.5)
    for t in ts: t.join()
    for n in waits: print(f"idle {n:>5}s -> {out.get(n)}")

ap = argparse.ArgumentParser()
ap.add_argument("server"); ap.add_argument("test", choices=["mapping","filtering","udp-ports","tcp-ports","udp-timeout","tcp-timeout"])
ap.add_argument("--count", type=int, default=50); ap.add_argument("--waits", default="")
a = ap.parse_args()
{"mapping": mapping, "filtering": filtering, "udp-ports": udp_ports, "tcp-ports": tcp_ports,
 "udp-timeout": lambda a: timeouts(a, udp_one), "tcp-timeout": lambda a: timeouts(a, tcp_one)}[a.test](a)
PY
OUT="baseline-$(date +%Y%m%d-%H%M)"; mkdir -p "$OUT"
step() { echo; echo "=== $(date +%H:%M:%S) $*" | tee -a "$OUT/progress.log"; }

step "check: is this the primary link?"
SEEN=$(curl -4 -s -m 10 "http://$SERVER:8080")
{ echo "server sees: $SEEN"; echo "ifconfig.me: $(curl -4 -s -m 10 https://ifconfig.me)"; } | tee "$OUT/00-check.txt"
if [ -n "${PRIMARY_PUBLIC_IP:-}" ] && [ "${SEEN%:*}" != "$PRIMARY_PUBLIC_IP" ]; then
  echo "warning: the server sees ${SEEN%:*}, not PRIMARY_PUBLIC_IP from .env. Is the Mac on the primary network? (The ISP can also change your public IP.)"
fi

step "TCP idle timeout in the background (waits $TCP_WAITS s)"
caffeinate -i python3 a1cli.py "$SERVER" tcp-timeout --waits "$TCP_WAITS" > "$OUT/9b-tcp-timeout.txt" 2>&1 &
TCP_PID=$!
T0=$(date +%s)
caffeinate -i -w "$TCP_PID" &

step "mapping x3 and filtering"
{ for i in 1 2 3; do echo "--- mapping, try $i"; python3 a1cli.py "$SERVER" mapping; done; echo; python3 a1cli.py "$SERVER" filtering; } 2>&1 | tee "$OUT/7-mapping-filtering.txt"

step "port allocation"
python3 a1cli.py "$SERVER" udp-ports --count 50 2>&1 | tee "$OUT/8-ports-udp.txt"
python3 a1cli.py "$SERVER" tcp-ports --count 50 2>&1 | tee "$OUT/8-ports-tcp.txt"

step "UDP idle timeout (about 6 minutes)"
python3 a1cli.py "$SERVER" udp-timeout --waits "$UDP_WAITS" 2>&1 | tee "$OUT/9a-udp-timeout.txt"

step "latency"
{ echo "--- ping $SERVER"; ping -c 50 -i 0.5 "$SERVER" | tail -3; echo "--- ping 1.1.1.1"; ping -c 50 -i 0.5 1.1.1.1 | tail -3; } 2>&1 | tee "$OUT/10-latency.txt"

step "waiting for the TCP test to finish"
wait "$TCP_PID"
cat "$OUT/9b-tcp-timeout.txt"
for f in "$OUT"/[0-9]*.txt; do echo "##### $(basename "$f")"; cat "$f"; echo; done > "$OUT/ALL.txt"
step "done in $(( ($(date +%s) - T0) / 60 )) min. Send me $DIR/$OUT/ALL.txt"
