#!/bin/bash
# A1 CGNAT test server. Paste as DigitalOcean "User data" when creating the droplet (Ubuntu), or run as root over SSH.
set -e
install -d /opt/a1
cat > /opt/a1/a1srv.py <<'PY'
#!/usr/bin/env python3
"""A1 CGNAT test server (run on the Hetzner VM). Python 3 standard library only.
Tells each client which public IP:port it arrives from, and sends delayed replies
for the idle-timeout tests.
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
PY
cat > /etc/systemd/system/a1srv.service <<'UNIT'
[Unit]
Description=A1 CGNAT test server
After=network-online.target
Wants=network-online.target
[Service]
ExecStart=/usr/bin/python3 /opt/a1/a1srv.py
Restart=always
DynamicUser=yes
[Install]
WantedBy=multi-user.target
UNIT
cat > /etc/systemd/system/iperf3-srv.service <<'UNIT'
[Unit]
Description=iperf3 server for A1 CGNAT tests
After=network-online.target
Wants=network-online.target
[Service]
ExecStart=/usr/bin/iperf3 -s
Restart=always
DynamicUser=yes
[Install]
WantedBy=multi-user.target
UNIT
export DEBIAN_FRONTEND=noninteractive
apt-get update -q && apt-get install -y -q iperf3
systemctl daemon-reload
systemctl enable --now a1srv iperf3-srv
if ufw status | grep -q "Status: active"; then
  ufw allow 8080,8081,5201/tcp
  ufw allow 5000,5001/udp
fi
