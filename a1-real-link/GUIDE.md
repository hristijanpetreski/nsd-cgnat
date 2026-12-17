# A1 CGNAT measurement guide

Written 2026-12-13. Exported from the original guide document on 2026-12-17; see README.md for how the real run differed (DigitalOcean instead of Hetzner, runner scripts).

## Overview

The whole run takes about half a day of mostly waiting: roughly 2 hours of hands-on work, plus a 2-hour TCP timeout test and a few hours of IP logging that run in the background.

Everything here is measured from outside A1's network. What it says about A1's CGN (port allocation, timeouts, NAT type) is inferred from what the server and the PC see, not read from A1's equipment. Your Dream Machine also does its own NAT in front of A1's CGN, so every A1 result is the combined effect of both. The primary-link baseline in Phase 6 shows what the Dream Machine does on its own; the difference is A1's part.

### Where each step runs

| Phase | Where | What happens | Rough time |
| --- | --- | --- | --- |
| 0 | PC | Install tools, save the client script | 10 min |
| 1 | Hetzner server | Create the VM, start the test server and iperf3 | 15 min |
| 2 | UniFi UI, then PC | Route only the test PC out through WAN2 (A1) and check it | 10 min |
| 3 | PC through A1 | Tests 1–6: no server needed; start the IP logger | 20 min |
| 4 | PC through A1 + Hetzner | Tests 7–10: NAT type, port allocation, idle timeouts, speed | 30 min + 2 h in background |
| 5 | UniFi UI + Hetzner + phone | Test 11: inbound reachability through a port forward on WAN2 | 10 min |
| 6 | PC through primary + Hetzner | Baseline: repeat tests 2, 3 and 7–10 on the primary link | 30 min |
| 7 | UniFi UI, Hetzner console, PC | Clean-up | 10 min |

Phases 3 to 5 all need the policy route on. Phase 6 needs it paused. Let the background jobs from Phases 3 and 4 finish before you start Phase 6, because they must run over A1.

### Placeholders used below

- `HETZNER_IP`: the public IPv4 of your Hetzner server.
- `A1_PUBLIC_IP`: the address the internet sees for you on A1 (you find it in test 1).
- `WAN2_IP`: the WAN2 address the Dream Machine shows (expected in 100.64.0.0/10).
- `PC_IP`: the test PC's LAN address.

### Recording results

Type results straight into the Results sheet table near the end, or paste the raw output of each command in the chat with its test number (for example "Test 8, run 1"). Raw output is better for the paper, because I can quote exact numbers from it.

## Phase 0: Prepare the test PC (on the PC, any link)

The commands assume Arch Linux with pacman. Note which of these packages you already had, so clean-up removes only the new ones.

```bash
sudo pacman -Syu --needed curl mtr traceroute bind whois iperf3 python tmux
```

- `mtr`, `traceroute`: path tests. `mtr` is the terminal version; `mtr-gtk` is a separate GUI package you don't need.
- `bind`: Arch ships `dig` inside the full BIND package (the old `bind-tools` was merged into it). Installing it doesn't start a DNS server, because Arch doesn't enable services on install.
- `whois`: address owner lookup. `iperf3`: throughput. `tmux`: keeps the long background tests running if a terminal closes.
- `stunclient` (test 3) is not in the official repositories. It comes from the AUR package `stuntman`. With an AUR helper: `yay -S stuntman`. Without one: `git clone https://aur.archlinux.org/stuntman.git && cd stuntman && makepkg -si`. The AUR is user-maintained, so read the PKGBUILD before building. Run `stunclient --help` afterwards to confirm it installed. It is optional: if you skip it, skip test 3 too, since test 7 already queries Google's and Cloudflare's STUN servers.

Save the client script. It uses only the Python standard library and paces its probes 0.2 s apart, so A1 sees a few dozen small packets per test.

```bash
mkdir -p ~/a1test && cd ~/a1test
cat > a1cli.py <<'EOF'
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
EOF
python3 a1cli.py -h
```

The last command should print the usage line with the six test names. That confirms the file was saved whole.

## Phase 1: Set up the Hetzner server (Hetzner console, then SSH)

The server tells each client which public IP and port it arrives from, and sends delayed replies for the timeout tests. Hetzner bills cloud servers by the hour, so it costs little as long as you delete it in Phase 7.

1. In the Hetzner Cloud console, create a server: Ubuntu, Debian or Fedora (current release), the smallest shared-vCPU type, a location close to you, with your SSH key. Note its IPv4 as `HETZNER_IP`.
2. Leave out a Hetzner Cloud Firewall, or if you add one, allow inbound TCP 22, 8080, 8081, 5201, UDP 5000–5001 and ICMP. On Fedora, also check the server's own firewall after logging in (step 3).
3. Log in and install the tools. The commands differ by distribution:

```bash
ssh root@HETZNER_IP

# Debian or Ubuntu
apt update && DEBIAN_FRONTEND=noninteractive apt install -y iperf3 tmux python3

# Fedora
dnf install -y iperf3 tmux python3

# Fedora only: if this prints "running", open the test ports until the next reboot
firewall-cmd --state
firewall-cmd --add-port=8080-8081/tcp --add-port=5201/tcp --add-port=5000-5001/udp
```

The non-interactive flag on Debian and Ubuntu skips iperf3's question about running as a daemon (it stays off). The Fedora firewall change is runtime-only, so it disappears when the server restarts, which suits a temporary server.

4. Save the server script (still on the server):

```bash
mkdir -p ~/a1test && cd ~/a1test
cat > a1srv.py <<'EOF'
#!/usr/bin/env python3
"""A1 CGNAT test server (run on the Hetzner VM). Python 3 standard library only.
  TCP 8080  HTTP: replies "IP:PORT" (the client's address as seen here)
  TCP 8081  hold: client sends "N\n"; after N idle seconds we send "late IP:PORT\n"
  UDP 5000  "who"    -> "IP:PORT" from 5000
            "other"  -> "IP:PORT" from 5001 (filtering test)
            "hold N" -> "ack" now, then "late" from 5000 after N idle seconds
  UDP 5001  "who"    -> "IP:PORT" from 5001
"""
import asyncio, datetime, socket

def log(*a):
    print(datetime.datetime.now().strftime("%H:%M:%S"), *a, flush=True)

async def http(reader, writer):
    ip, port = writer.get_extra_info("peername")[:2]
    try:
        await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 2)
    except Exception:
        pass
    body = f"{ip}:{port}\n".encode()
    writer.write(b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
    await writer.drain(); writer.close()
    log("tcp-who", f"{ip}:{port}")

async def hold(reader, writer):
    ip, port = writer.get_extra_info("peername")[:2]
    try:
        n = int((await asyncio.wait_for(reader.readline(), 10)).strip())
        log("tcp-hold", f"{ip}:{port}", f"{n}s")
        await asyncio.sleep(n)
        writer.write(f"late {ip}:{port}\n".encode()); await writer.drain()
        log("tcp-late sent", f"{ip}:{port}", f"{n}s")
        await asyncio.sleep(5)
    except Exception as e:
        log("tcp-hold error", f"{ip}:{port}", repr(e))
    writer.close()

SOCKS = {}
TIMERS = {}

class Udp(asyncio.DatagramProtocol):
    def __init__(self, port): self.port = port
    def connection_made(self, t): self.t = t; SOCKS[self.port] = t
    def datagram_received(self, data, addr):
        msg = data.decode(errors="replace").strip().split()
        if not msg: return
        me = f"{addr[0]}:{addr[1]}".encode()
        if msg[0] == "who":
            self.t.sendto(me, addr)
        elif msg[0] == "other" and self.port == 5000:
            SOCKS[5001].sendto(me, addr)
        elif msg[0] == "hold" and len(msg) == 2 and self.port == 5000:
            n = min(int(msg[1]), 7200)
            self.t.sendto(b"ack " + me, addr)
            old = TIMERS.pop(addr, None)
            if old: old.cancel()
            loop = asyncio.get_running_loop()
            TIMERS[addr] = loop.call_later(n, self.late, addr, n)
            log("udp-hold", me.decode(), f"{n}s")
    def late(self, addr, n):
        TIMERS.pop(addr, None)
        self.t.sendto(f"late {n}".encode(), addr)
        log("udp-late sent", f"{addr[0]}:{addr[1]}", f"{n}s")

async def main():
    await asyncio.start_server(http, "0.0.0.0", 8080)
    await asyncio.start_server(hold, "0.0.0.0", 8081)
    loop = asyncio.get_running_loop()
    for p in (5000, 5001):
        await loop.create_datagram_endpoint(lambda p=p: Udp(p), local_addr=("0.0.0.0", p), family=socket.AF_INET)
    log("a1srv up: tcp 8080 8081, udp 5000 5001")
    await asyncio.Event().wait()

asyncio.run(main())
EOF
```

5. Start the test server and iperf3 in one `tmux` session, so they keep running after you disconnect:

```bash
tmux new -d -s a1 'python3 ~/a1test/a1srv.py | tee ~/a1test/server.log'
tmux new-window -t a1 'iperf3 -s'
tmux attach -t a1     # watch the log; detach with Ctrl-b then d
```

6. Check it from the PC (still on your normal link, before Phase 2):

```bash
cd ~/a1test
python3 a1cli.py HETZNER_IP tcp-ports --count 1
python3 a1cli.py HETZNER_IP udp-ports --count 1
```

Each should print one line like `51234 -> <your static IP>:51234`. If it hangs or prints `None`, check the Hetzner firewall from step 2 before going on.

The server log also matters for the paper: it records, with timestamps, every address the server saw and when each late reply went out.

## Phase 2: Route only the test PC through A1 (UniFi UI, then PC)

A policy-based route sends the test PC's internet traffic out WAN2 while every other device stays on the primary link. Nothing else on the network changes.

The menu moved between UniFi Network versions. Ubiquiti's [Policy-Based Routing article](https://help.ui.com/hc/en-us/articles/12566175125783) gives **Settings > Policy Table > Create New Policy > Route** for 9.4 and **Settings > Policy Engine > Policy-Based Routes > Create Route** for 9.3. Older versions use a different menu. If neither path matches what you see, tell me your UniFi Network version and I'll find the right one.

1. Give the test PC a fixed LAN address in the UniFi client settings (fixed IP), so the rule keeps matching it. Note it as `PC_IP`.
2. Create the route with these settings:
   - **Name:** `A1 CGNAT test`
   - **Interface:** WAN2 (A1)
   - **Kill Switch:** on. If WAN2 drops, the PC loses internet instead of silently falling back to the primary link, which would spoil the results.
   - **Source:** Device, the test PC only
   - **Destination:** Any
3. Save, then on the PC check where traffic leaves:

```bash
curl -4 -s https://ifconfig.me; echo
```

It should print an address that is **not** your static primary IP. If it still prints the static IP, the rule is not matching the PC yet: renew the PC's DHCP lease (or reconnect its network) and try again.

The route covers IPv4. Whether it also steers IPv6 is not stated in that article, which test 4 takes into account.

While the route is on, anything else this PC does also goes out through A1. Close large downloads, sync clients and VPNs during the tests: a VPN would hide the CGN entirely.

## Phase 3: Tests that need no server (PC through A1)

Run these on the PC with the policy route on. Start test 5 first, because it runs in the background for a few hours.

### Test 5: Public IP stability and pooling (start first, runs in the background)

The logger asks for your public IPv4 every 10 minutes. Leave it running at least 3 hours, ideally overnight.

```bash
cd ~/a1test
tmux new -d -s iplog 'while true; do echo "$(date -Is) $(curl -4 -s -m 10 https://ifconfig.me)"; sleep 600; done | tee ip-log.txt'
```

Then check whether different destinations see the same public IP at the same moment:

```bash
for u in https://ifconfig.me https://api.ipify.org https://icanhazip.com; do echo "$u $(curl -4 -s -m 10 $u)"; done
```

- Same address in every line of the log: A1 keeps your mapping on one public IP (or the logger simply never went idle long enough for it to change).
- Different addresses over time or across the three services: A1 assigns from a pool. Different addresses at the same moment would mean non-paired pooling, which RFC 4787 (REQ-2) recommends against.

### Test 1: WAN address vs public address

This is the plainest proof of CGNAT.

1. In the UniFi UI, open the WAN2 details and note its IPv4 address and gateway as `WAN2_IP`.
2. On the PC, note the public address:

```bash
curl -4 -s https://ifconfig.me; echo
```

That value is `A1_PUBLIC_IP`. CGNAT is confirmed when `WAN2_IP` is in 100.64.0.0/10 (100.64.0.0 to 100.127.255.255, the RFC 6598 shared address space) and differs from `A1_PUBLIC_IP`. A private 10.x or 172.16–31.x WAN address would also point to carrier NAT, just without the RFC 6598 range.

### Test 2: Path through A1

```bash
traceroute -n -4 1.1.1.1
mtr -4 -n -r -c 30 1.1.1.1
```

`traceroute -n` skips DNS names; `mtr -r -c 30` sends 30 probes per hop and prints a report with loss and latency. Expected: hop 1 is the Dream Machine, hop 2 is A1's gateway on the WAN2 subnet, then a few hops with 100.64.x.x or 10.x addresses, then public A1 addresses. The CGN most likely sits where the addresses switch from shared or private to public. That is an inference: the CGN itself may not answer traceroute, and lines of `*` are normal. Run the same two commands against `HETZNER_IP` too.

### Test 3: NAT type with a public STUN server

```bash
stunclient stun.l.google.com 19302
stunclient --mode full stunserver2025.stunprotocol.org
```

The first line is a basic binding test: it prints your local address and the mapped (public) address. The second asks for full mode, which reports mapping and filtering behaviour, but only when the server has a second IP address for the RFC 5780 tests. If the full-mode lines fail or are missing, that server doesn't offer it; test 7 covers the same ground with your Hetzner server. [stunprotocol.org](https://stunprotocol.org/) lists `stunserver2025.stunprotocol.org` on UDP and TCP 3478.

If you didn't install `stunclient` from the AUR (Phase 0), skip this test here and in Phase 6.

### Test 4: IPv6

```bash
ip -6 addr show scope global
curl -6 -s -m 10 https://ifconfig.co; echo
```

Also look in the UniFi WAN2 details for an IPv6 address or prefix. If the PC gets an IPv6 address, check who owns it with `whois <the IPv6 address> | grep -iE 'netname|org|descr'`: it may come from the primary link, since the policy route is IPv4. A1 IPv6 on WAN2 would be the way around CGNAT for IPv6-capable services; none at all means every connection on this link depends on the CGN.

### Test 6: Reputation and owner of the shared address

```bash
curl -s https://ipinfo.io/A1_PUBLIC_IP; echo
whois A1_PUBLIC_IP | grep -iE 'netname|descr|org|country|route'
dig -x A1_PUBLIC_IP +short
```

`ipinfo.io` gives the geolocation and owning network, `whois` the registry record, `dig -x` the reverse DNS name (names with words like dynamic or pool are common for shared addresses). For blacklists, open [Spamhaus IP check](https://check.spamhaus.org/) in a browser and look up `A1_PUBLIC_IP`. A listing in a policy list for dynamic or end-user ranges is normal for consumer addresses. A listing for abuse is the interesting finding: on a shared address, it can come from any other A1 customer behind the same IP.

## Phase 4: Tests against the Hetzner server (PC through A1)

Still on the PC with the policy route on, from `~/a1test`. Start the TCP timeout test first, because it takes just over 2 hours; the other tests can run while it waits.

### Test 9b: TCP idle timeout (start first, runs about 2 hours)

```bash
cd ~/a1test
tmux new -d -s tcpto 'python3 a1cli.py HETZNER_IP tcp-timeout --waits 300,900,1800,3600,7500 | tee tcp-timeout-a1.txt'
```

Five TCP connections open at once and go silent; after 5, 15, 30, 60 and 125 minutes the server sends one line down each. `ALIVE` means the mapping survived that long idle. `EXPIRED` or `RESET` means a NAT on the path dropped it. RFC 5382 (REQ-5) says an established TCP mapping must survive at least 2 hours 4 minutes idle, which the 7500 s connection checks. The results file fills in when the last one finishes.

### Test 7: Mapping and filtering behaviour (RFC 4787)

```bash
python3 a1cli.py HETZNER_IP mapping
python3 a1cli.py HETZNER_IP filtering
```

`mapping` sends from one UDP socket to four destinations: two ports on your server, Google's and Cloudflare's STUN servers. Each reports the public IP:port it saw.

- Same public IP:port everywhere: endpoint-independent mapping (EIM), which RFC 4787 (REQ-1) and RFC 6888 require of a CGN.
- Changes with each destination: address- or port-dependent mapping, the "symmetric NAT" that breaks peer-to-peer apps.

`filtering` opens a mapping to server port 5000, then has the server answer from port 5001, which the PC never contacted.

- Answer from 5001 not received: address-and-port-dependent filtering.
- Answer received: endpoint-independent or address-dependent filtering. Telling those two apart needs a reply from a second server IP, which a single Hetzner server doesn't have; say so in the paper rather than guess.

### Test 8: Port allocation pattern (run twice, at least 30 minutes apart)

```bash
python3 a1cli.py HETZNER_IP udp-ports --count 50 | tee ports-udp-a1-run1.txt
python3 a1cli.py HETZNER_IP tcp-ports --count 50 | tee ports-tcp-a1-run1.txt
```

Each line is `local port -> public IP:port`, as the server saw it. The summary at the end gives the min, max and span of public ports, how many kept the PC's local port, and the steps between consecutive ports. After 30 minutes or more, repeat both with `run2` in the file names.

| What you see | What it suggests about A1's CGN |
| --- | --- |
| Public port equals local port in most lines | Port preservation (the Dream Machine and the CGN both kept the port) |
| All ports inside a narrow range, the same range in both runs | A fixed port block per subscriber, possibly deterministic NAT (RFC 7422) |
| Narrow range, but a different range in run 2 | Port blocks handed out on demand (bulk port allocation) |
| Ports spread over 1024–65535 with random steps | Per-connection random allocation (RFC 6056 style) |
| Steps of +1 or +2 | Sequential allocation |
| More than one public IP in the summary | Several public addresses per subscriber, worth noting with test 5 |

These are inferences from a 50-probe sample, not a reading of A1's configuration. Phase 6 runs the same test on the primary link, which shows what the Dream Machine does to ports on its own.

### Test 9a: UDP idle timeout (about 6 minutes)

```bash
python3 a1cli.py HETZNER_IP udp-timeout --waits 15,30,45,60,90,120,180,240,300 | tee udp-timeout-a1.txt
```

Nine UDP sockets each exchange two packets with the server 3 s apart, then go silent. The server sends one late packet after the given number of seconds. `ALIVE` means the mapping was still open; `EXPIRED` means it had closed. The first wait that expires brackets the timeout (for example, alive at 90 s and expired at 120 s means it lies between them). RFC 4787 (REQ-5) says a UDP mapping must not expire in less than 2 minutes and recommends 5 minutes or more.

The Dream Machine has its own UDP timeout in front of A1's, and the result is whichever is shorter. Phase 6 measures the Dream Machine alone; if A1's result is shorter than that, the difference belongs to A1.

### Test 10: Latency and throughput

```bash
ping -c 50 -i 0.5 HETZNER_IP | tail -3
ping -c 50 -i 0.5 1.1.1.1 | tail -3
iperf3 -c HETZNER_IP -t 10        # upload: PC to server
iperf3 -c HETZNER_IP -t 10 -R     # download: server to PC
```

Note the average and mdev from `ping` and the receiver bitrate from each `iperf3` run. Each iperf3 run lasts 10 s, which is enough for a comparison and light on the link. CGN itself usually adds little latency; differences here mostly reflect A1's path and plan, so compare them with Phase 6 rather than reading them as CGN cost.

### Before you leave Phase 4

Wait for the TCP timeout test to finish and let the IP logger collect at least 3 hours, then stop the logger with `tmux kill-session -t iplog` (`tmux ls` lists what is still running; `tmux attach -t tcpto` shows it). Both must run over A1, so don't pause the route until they are done.

## Phase 5: Inbound reachability (UniFi UI, PC, Hetzner, phone)

### Test 11: Port forward on WAN2

This shows the main practical cost of CGNAT: a port forward on your own router can't be reached from the internet, because A1's CGN has no rule for it.

1. On the PC, start a small web server in an empty folder:

```bash
mkdir -p ~/a1test/www && cd ~/a1test/www
python3 -m http.server 8090 --bind 0.0.0.0
```

2. Control check from another device on your LAN: `curl -m 5 http://PC_IP:8090/` should return a directory listing. If it doesn't, a firewall on the PC is blocking port 8090; fix that first, or the test proves nothing.
3. In the UniFi Network settings, create a port forwarding rule: WAN interface **WAN2**, external port 8090, protocol TCP, forward to `PC_IP` port 8090. Tell me if you can't find the WAN interface option in your version.
4. From the Hetzner server, try both the public and the WAN2 address:

```bash
curl -m 10 -v http://A1_PUBLIC_IP:8090/
curl -m 10 -v http://WAN2_IP:8090/
```

5. On your phone, turn Wi-Fi off and open `http://A1_PUBLIC_IP:8090/` in the browser over mobile data.

Expected: all three attempts fail, and the web server on the PC logs no request from outside. Note the exact error: a timeout means A1 silently drops the packets; "connection refused" means something on A1's side answered with a reset. The `WAN2_IP` attempt fails for a simpler reason: 100.64.0.0/10 addresses aren't routed on the public internet. Delete the port forward as soon as you have the result, and stop the web server with Ctrl-C.

## Phase 6: Baseline on the primary link (PC through primary, Hetzner)

The baseline shows what your Dream Machine does on its own, without A1's CGN behind it. On the primary link the server sees your static IP, and the only NAT on the path is the Dream Machine.

1. In the UniFi UI, pause the `A1 CGNAT test` route (switch it off, or delete it and recreate it later if your version has no off switch).
2. Check: `curl -4 -s https://ifconfig.me; echo` must now print your static primary IP.
3. Repeat the tests, saving each output under a `-primary` name:

```bash
cd ~/a1test
mtr -4 -n -r -c 30 HETZNER_IP | tee mtr-primary.txt
stunclient stun.l.google.com 19302 | tee stun-primary.txt
python3 a1cli.py HETZNER_IP mapping | tee mapping-primary.txt
python3 a1cli.py HETZNER_IP filtering | tee filtering-primary.txt
python3 a1cli.py HETZNER_IP udp-ports --count 50 | tee ports-udp-primary.txt
python3 a1cli.py HETZNER_IP tcp-ports --count 50 | tee ports-tcp-primary.txt
python3 a1cli.py HETZNER_IP udp-timeout --waits 15,30,45,60,90,120,180,240,300 | tee udp-timeout-primary.txt
ping -c 50 -i 0.5 HETZNER_IP | tail -3 | tee ping-primary.txt
iperf3 -c HETZNER_IP -t 10 | tee iperf-up-primary.txt
iperf3 -c HETZNER_IP -t 10 -R | tee iperf-down-primary.txt
```

The TCP timeout baseline is optional: it takes another 2 hours and only confirms that the Dream Machine keeps idle TCP mappings past 2 hours 4 minutes. Run it the same way as test 9b if you want the comparison complete:

```bash
tmux new -d -s tcpto 'python3 a1cli.py HETZNER_IP tcp-timeout --waits 300,900,1800,3600,7500 | tee tcp-timeout-primary.txt'
```

How to read the pairs: where the primary result and the A1 result match, the behaviour comes from the Dream Machine (or both NATs behave alike). Where A1's result is worse (a shorter timeout, changed ports, symmetric mapping), the difference is attributable to A1's CGN.

## Results sheet

Fill in the cells as you go, or leave them empty and paste outputs in the chat with the test number. Note the date and time of each run in the last column; the paper needs it.

| Test | What to record | A1 (WAN2) | Primary baseline | Date, time, notes |
| --- | --- | --- | --- | --- |
| 1 | `WAN2_IP` and gateway from UniFi |  | not applicable |  |
| 1 | `A1_PUBLIC_IP` from ifconfig.me |  | static IP |  |
| 2 | Hop where addresses turn public; hop count to Hetzner |  |  |  |
| 3 | stunclient mapped address; full-mode result if any |  |  |  |
| 4 | IPv6 on PC and WAN2 (yes/no, whose prefix) |  | not applicable |  |
| 5 | Public IP changes over the log (count, times) |  | not applicable |  |
| 5 | Same IP from all three services at once? |  | not applicable |  |
| 6 | ipinfo org and city; rDNS name; Spamhaus result |  | not applicable |  |
| 7 | Mapping verdict |  |  |  |
| 7 | Filtering verdict |  |  |  |
| 8 | UDP ports run 1: span, kept local port, steps |  |  |  |
| 8 | UDP ports run 2: same range as run 1? |  | not applicable |  |
| 8 | TCP ports run 1: span, kept local port, steps |  |  |  |
| 8 | TCP ports run 2: same range as run 1? |  | not applicable |  |
| 9a | UDP: last ALIVE wait and first EXPIRED wait (s) |  |  |  |
| 9b | TCP: last ALIVE wait and first EXPIRED or RESET (s) |  | optional |  |
| 10 | Ping to Hetzner: avg / mdev (ms) |  |  |  |
| 10 | Ping to 1.1.1.1: avg / mdev (ms) |  |  |  |
| 10 | iperf3 upload / download (Mbit/s) |  |  |  |
| 11 | Public IP, WAN2 IP, phone: result and exact error |  | not applicable |  |

### Files to send me

From the PC, everything in `~/a1test` except the scripts and `www`: `ip-log.txt`, the `ports-*`, `udp-timeout-*`, `tcp-timeout-*` files and the `-primary` files. From the server, `~/a1test/server.log`, which has a timestamp for every probe and late reply. Copy it to the PC before you delete the server:

```bash
scp root@HETZNER_IP:~/a1test/server.log ~/a1test/server.log
```

For tests whose output wasn't saved to a file (1–4, 6, 7 and 10 on A1), paste the terminal output in the chat.

## Phase 7: Clean-up

Do this once the files are copied off the server and sent. After it, the network is as it was before the tests.

### UniFi UI

- [ ] Delete the WAN2 port forward from test 11, if it is still there.
- [ ] Delete the `A1 CGNAT test` policy route.
- [ ] Remove the PC's fixed IP, if you set it only for these tests.

### Hetzner console

- [ ] Copy `server.log` to the PC (see Files to send me).
- [ ] Delete the server. Billing stops when it is deleted; just switching it off keeps billing.
- [ ] Delete the Cloud Firewall and the SSH key entry in the Hetzner project, if you created them only for this.

### PC

```bash
tmux kill-server                        # stops any test sessions still running
ssh-keygen -R HETZNER_IP                # removes the server's key from known_hosts
sudo pacman -Rns mtr traceroute bind whois iperf3 stuntman   # only the ones you didn't have before Phase 0
```

`pacman -Rns` also removes dependencies that nothing else needs.

`tmux kill-server` closes every tmux session on the PC, so skip it if you use tmux for other work and kill the `iplog` and `tcpto` sessions by name instead. Keep `~/a1test` until I've confirmed I have everything for the paper, then delete it with `rm -r ~/a1test`.
