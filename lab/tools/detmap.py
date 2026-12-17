#!/usr/bin/env python3
"""Deterministic CGN mapping in the spirit of RFC 7422, scaled down for the lab.

Inside subscriber 100.64.0.h (h = 1..254) always gets
    public 198.51.100.254, ports  BASE + (h-1)*BLOCK  ..  BASE + h*BLOCK - 1
so the operator can answer "who used 198.51.100.254:2050 at 10:03?" with
arithmetic instead of a per-connection log.

  detmap.py nft --oif eth1     nftables rules for the CGN (one per subscriber)
  detmap.py table              the whole mapping as CSV (this IS the "log")
  detmap.py forward 100.64.0.11
  detmap.py reverse 198.51.100.254 2050
"""
import argparse, ipaddress, sys

PREFIX = ipaddress.ip_network("100.64.0.0/24")
PUBLIC = "198.51.100.254"
BASE, BLOCK = 1024, 100


def forward(ip):
    h = int(ipaddress.ip_address(ip)) - int(PREFIX.network_address)
    if not 1 <= h <= 254:
        raise SystemExit(f"{ip} is not a subscriber address in {PREFIX}")
    start = BASE + (h - 1) * BLOCK
    return PUBLIC, start, start + BLOCK - 1


def reverse(pub, port):
    if pub != PUBLIC or port < BASE:
        return None
    h = (port - BASE) // BLOCK + 1
    if h > 254:
        return None
    return str(PREFIX.network_address + h)


ap = argparse.ArgumentParser()
sub = ap.add_subparsers(dest="cmd", required=True)
n = sub.add_parser("nft"); n.add_argument("--oif", required=True)
sub.add_parser("table")
f = sub.add_parser("forward"); f.add_argument("ip")
r = sub.add_parser("reverse"); r.add_argument("pub"); r.add_argument("port", type=int)
a = ap.parse_args()

if a.cmd == "nft":
    for h in range(1, 255):
        ip = str(PREFIX.network_address + h)
        pub, s, e = forward(ip)
        print(f'oifname "{a.oif}" ip saddr {ip} meta l4proto {{ tcp, udp }} snat to {pub}:{s}-{e}')
elif a.cmd == "table":
    print("inside_ip,public_ip,port_first,port_last")
    for h in range(1, 255):
        ip = str(PREFIX.network_address + h)
        pub, s, e = forward(ip)
        print(f"{ip},{pub},{s},{e}")
elif a.cmd == "forward":
    pub, s, e = forward(a.ip)
    print(f"{a.ip} -> {pub}:{s}-{e}")
else:
    who = reverse(a.pub, a.port)
    print(f"{a.pub}:{a.port} -> {who or 'not in a deterministic block'}")
