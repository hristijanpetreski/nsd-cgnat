#!/usr/bin/env python3
"""Generate ordinary subscriber traffic: N short HTTP connections plus M UDP
"lookups" (each from a new socket, like DNS queries from a stub resolver).
  workload.py --http 198.51.100.200:80 --n 100 --udp 198.51.100.200:3478 --m 50"""
import argparse, json, socket, time, uuid

ap = argparse.ArgumentParser()
ap.add_argument("--http", default="198.51.100.200:80")
ap.add_argument("--n", type=int, default=100)
ap.add_argument("--udp", default="198.51.100.200:3478")
ap.add_argument("--m", type=int, default=50)
a = ap.parse_args()

h, p = a.http.rsplit(":", 1)
ok_tcp = 0
for _ in range(a.n):
    try:
        with socket.create_connection((h, int(p)), timeout=3) as s:
            s.sendall(b"GET / HTTP/1.0\r\n\r\n")
            if s.recv(512):
                ok_tcp += 1
    except OSError:
        pass

h, p = a.udp.rsplit(":", 1)
ok_udp = 0
for _ in range(a.m):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(2)
    s.sendto(json.dumps({"op": "map", "id": uuid.uuid4().hex[:8]}).encode(), (h, int(p)))
    try:
        s.recvfrom(2048)
        ok_udp += 1
    except socket.timeout:
        pass
    s.close()

print(json.dumps({"host": socket.gethostname(), "tcp_ok": ok_tcp, "tcp_tried": a.n,
                  "udp_ok": ok_udp, "udp_tried": a.m}))
