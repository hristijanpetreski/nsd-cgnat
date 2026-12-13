#!/usr/bin/env python3
"""Lab server. Tells each client which source address/port it sees, i.e. the
address after all NAT layers. Standard library only.

  --http PORT   TCP: answers one HTTP request with "client=IP:PORT server=NAME", then closes
  --hold PORT   TCP: sends that line, then keeps the connection open until the client closes it
  --udp PORT    UDP: small STUN-like protocol (JSON), see handle_udp()
  --peer IP     the other server, used for "reply from a different IP" filtering tests
"""
import argparse, asyncio, json, socket

ARGS = None
UDP_SOCKS = {}  # local port -> transport


def line(peer):
    return f"client={peer[0]}:{peer[1]} server={ARGS.name}\n"


async def http_handler(reader, writer):
    peer = writer.get_extra_info("peername")
    try:  # read the request if the client sends one (curl does, nc may not)
        await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 1.0)
    except Exception:
        pass
    body = line(peer).encode()
    writer.write(b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nContent-Length: "
                 + str(len(body)).encode() + b"\r\n\r\n" + body)
    await writer.drain()
    writer.close()


async def hold_handler(reader, writer):
    peer = writer.get_extra_info("peername")
    writer.write(line(peer).encode())
    await writer.drain()
    try:
        await asyncio.wait_for(reader.read(), 600)  # until the client closes
    except Exception:
        pass
    writer.close()


class Udp(asyncio.DatagramProtocol):
    """Requests are JSON objects:
      {"op":"map"}                       -> reply {"mapped":"ip:port"} from the same socket
      {"op":"filter","via":"same"}       -> reply from the same IP and port
      {"op":"filter","via":"port"}       -> reply from the same IP, the OTHER UDP port
      {"op":"filter","via":"ip"}         -> ask the peer server to reply from a different IP
      {"op":"relay","to":[ip,port],...}  -> (peer only) send a reply to that address
    This is the idea of RFC 5780 NAT behaviour discovery, without the STUN wire format."""

    def __init__(self, port):
        self.port = port

    def connection_made(self, transport):
        self.t = transport
        UDP_SOCKS[self.port] = transport

    def datagram_received(self, data, addr):
        try:
            req = json.loads(data)
        except Exception:
            return
        mapped = f"{addr[0]}:{addr[1]}"
        rid = req.get("id")
        op = req.get("op")
        if op == "map":
            self.reply(self.t, addr, {"id": rid, "mapped": mapped})
        elif op == "filter":
            via = req.get("via")
            if via == "same":
                self.reply(self.t, addr, {"id": rid, "via": "same", "mapped": mapped})
            elif via == "port":
                other = [p for p in UDP_SOCKS if p != self.port]
                if other:
                    self.reply(UDP_SOCKS[other[0]], addr, {"id": rid, "via": "port", "mapped": mapped})
            elif via == "ip" and ARGS.peer:
                msg = {"op": "relay", "to": list(addr), "id": rid, "mapped": mapped}
                self.t.sendto(json.dumps(msg).encode(), (ARGS.peer, self.port))
        elif op == "relay" and addr[0] == ARGS.peer:
            self.reply(self.t, tuple(req["to"]), {"id": rid, "via": "ip", "mapped": req.get("mapped")})

    def reply(self, transport, addr, obj):
        obj["server"] = f"{ARGS.name}:{transport.get_extra_info('sockname')[1]}"
        transport.sendto(json.dumps(obj).encode(), addr)


async def main():
    servers = []
    for p in ARGS.http:
        servers.append(await asyncio.start_server(http_handler, "0.0.0.0", p, backlog=1024))
    for p in ARGS.hold:
        servers.append(await asyncio.start_server(hold_handler, "0.0.0.0", p, backlog=1024))
    loop = asyncio.get_running_loop()
    for p in ARGS.udp:
        await loop.create_datagram_endpoint(lambda p=p: Udp(p), local_addr=("0.0.0.0", p),
                                            family=socket.AF_INET)
    print(f"labsrv {ARGS.name}: http={ARGS.http} hold={ARGS.hold} udp={ARGS.udp} peer={ARGS.peer}", flush=True)
    await asyncio.Event().wait()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="server")
    ap.add_argument("--http", type=int, action="append", default=[])
    ap.add_argument("--hold", type=int, action="append", default=[])
    ap.add_argument("--udp", type=int, action="append", default=[])
    ap.add_argument("--peer", default=None)
    ARGS = ap.parse_args()
    asyncio.run(main())
