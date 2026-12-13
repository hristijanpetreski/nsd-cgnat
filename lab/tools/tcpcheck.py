#!/usr/bin/env python3
"""tcpcheck.py HOST PORT -> one line: connected / refused (RST) / network unreachable / timeout."""
import errno, socket, sys
host, port = sys.argv[1], int(sys.argv[2])
try:
    socket.create_connection((host, port), timeout=3).close()
    print(f"{host}:{port} connected")
except ConnectionRefusedError:
    print(f"{host}:{port} refused (a TCP reset came back: nothing listens there)")
except socket.timeout:
    print(f"{host}:{port} timeout (packets silently dropped)")
except OSError as e:
    what = {errno.ENETUNREACH: "network unreachable (no route)",
            errno.EHOSTUNREACH: "host unreachable"}.get(e.errno, str(e))
    print(f"{host}:{port} {what}")
