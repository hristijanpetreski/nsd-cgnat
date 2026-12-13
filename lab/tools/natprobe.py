#!/usr/bin/env python3
"""NAT behaviour probe (client side). Talks to labsrv.py --udp.

  natprobe.py mapping   --server IP --server2 IP
      One local UDP socket sends to server:3478, server:3479 and server2:3478.
      Same mapped address every time = endpoint-independent mapping (RFC 4787 4.1).
  natprobe.py filtering --server IP
      Opens a mapping towards server:3478 only, then asks for replies from
      the same IP+port, the same IP on another port, and another IP (RFC 4787 5).
  natprobe.py listen    --server IP --seconds N
      Opens a mapping, prints it, then prints every packet that arrives (hairpin test).
  natprobe.py send      --to IP:PORT [--count N]
Output is one JSON object on stdout.
"""
import argparse, json, socket, sys, time, uuid


def sock(timeout=2.0):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("0.0.0.0", 0))
    s.settimeout(timeout)
    return s


def ask(s, dst, req, tries=3):
    req = dict(req, id=uuid.uuid4().hex[:8])
    for _ in range(tries):
        s.sendto(json.dumps(req).encode(), dst)
        deadline = time.time() + s.gettimeout()
        while time.time() < deadline:
            try:
                data, src = s.recvfrom(2048)
            except socket.timeout:
                break
            try:
                rep = json.loads(data)
            except Exception:
                continue
            if rep.get("id") == req["id"]:
                return rep, f"{src[0]}:{src[1]}"
    return None, None


def mapping(a):
    s = sock()
    local = s.getsockname()[1]
    targets = [(a.server, 3478), (a.server, 3479), (a.server2, 3478)]
    res = []
    for t in targets:
        rep, _ = ask(s, t, {"op": "map"})
        res.append({"dest": f"{t[0]}:{t[1]}", "mapped": rep and rep["mapped"]})
    m = [r["mapped"] for r in res]
    if None in m:
        verdict = "incomplete (no reply)"
    elif m[0] == m[1] == m[2]:
        verdict = "endpoint-independent mapping (EIM)"
    elif m[0] == m[1]:
        verdict = "address-dependent mapping (ADM)"
    else:
        verdict = "address-and-port-dependent mapping (APDM, 'symmetric')"
    return {"test": "mapping", "local_port": local, "results": res, "verdict": verdict}


def filtering(a):
    got = {}
    for via in ("same", "port", "ip"):
        s = sock(timeout=2.0)          # fresh socket = fresh mapping, only towards server:3478
        rep, src = ask(s, (a.server, 3478), {"op": "filter", "via": via}, tries=2)
        got[via] = {"received": rep is not None, "from": src}
        s.close()
    if got["ip"]["received"]:
        verdict = "endpoint-independent filtering (EIF)"
    elif got["port"]["received"]:
        verdict = "address-dependent filtering (ADF)"
    elif got["same"]["received"]:
        verdict = "address-and-port-dependent filtering (APDF)"
    else:
        verdict = "no reply at all (check connectivity)"
    return {"test": "filtering", "results": got, "verdict": verdict}


def listen(a):
    s = sock(timeout=2.0)
    rep, _ = ask(s, (a.server, 3478), {"op": "map"})
    print(json.dumps({"event": "mapped", "mapped": rep and rep["mapped"]}), flush=True)
    s.settimeout(0.5)
    end = time.time() + a.seconds
    while time.time() < end:
        try:
            data, src = s.recvfrom(2048)
            print(json.dumps({"event": "received", "from": f"{src[0]}:{src[1]}",
                              "data": data.decode(errors="replace")}), flush=True)
        except socket.timeout:
            pass
    return {"event": "done"}


def send(a):
    ip, port = a.to.rsplit(":", 1)
    s = sock()
    for i in range(a.count):
        s.sendto(f"hello-{i} from {socket.gethostname()}".encode(), (ip, int(port)))
        time.sleep(0.2)
    return {"event": "sent", "to": a.to, "count": a.count, "local_port": s.getsockname()[1]}


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["mapping", "filtering", "listen", "send"])
    ap.add_argument("--server", default="198.51.100.200")
    ap.add_argument("--server2", default="198.51.100.201")
    ap.add_argument("--seconds", type=float, default=8)
    ap.add_argument("--to")
    ap.add_argument("--count", type=int, default=3)
    a = ap.parse_args()
    out = {"mapping": mapping, "filtering": filtering, "listen": listen, "send": send}[a.cmd](a)
    print(json.dumps(out), flush=True)
