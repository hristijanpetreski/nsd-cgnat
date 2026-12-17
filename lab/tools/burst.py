#!/usr/bin/env python3
"""Open N TCP connections at the same time to labsrv's --hold port and keep them open.
Each successful connection learns its public (post-NAT) address from the server.
  burst.py --target 198.51.100.200:81 --count 150 --hold 20 --timeout 3 --label a1
Prints one JSON summary: ok, failed, public ports used (min/max/unique)."""
import argparse, asyncio, json, socket, time


async def one(host, port, timeout):
    try:
        r, w = await asyncio.wait_for(asyncio.open_connection(host, port), timeout)
        first = await asyncio.wait_for(r.readline(), timeout)
        return w, first.decode().strip()
    except Exception as e:
        return None, type(e).__name__


async def main(a):
    host, port = a.target.rsplit(":", 1)
    t0 = time.time()
    res = await asyncio.gather(*[one(host, int(port), a.timeout) for _ in range(a.count)])
    ok = [(w, info) for w, info in res if w]
    errors = {}
    for w, info in res:
        if not w:
            errors[info] = errors.get(info, 0) + 1
    ports = sorted(int(info.split()[0].split(":")[1]) for _, info in ok)
    pub_ips = sorted({info.split()[0].split("=")[1].split(":")[0] for _, info in ok})
    summary = {"label": a.label, "target": a.target, "attempted": a.count, "ok": len(ok),
               "failed": a.count - len(ok), "errors": errors, "public_ips": pub_ips,
               "port_min": ports[0] if ports else None, "port_max": ports[-1] if ports else None,
               "unique_ports": len(set(ports)), "connect_phase_s": round(time.time() - t0, 2)}
    print(json.dumps(summary), flush=True)
    await asyncio.sleep(a.hold)
    for w, _ in ok:
        w.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--target", required=True)
    ap.add_argument("--count", type=int, default=150)
    ap.add_argument("--hold", type=float, default=20)
    ap.add_argument("--timeout", type=float, default=3)
    ap.add_argument("--label", default=socket.gethostname())
    asyncio.run(main(ap.parse_args()))
