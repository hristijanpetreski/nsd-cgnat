# nsd-cgnat: a Docker lab for Carrier-Grade NAT

Practical part of the seminar paper on CGNAT for the course "Мрежни стандарди и уреди".
The lab builds a small ISP inside Docker: home routers (CPE), a carrier-grade NAT (CGN),
"internet" servers and an IPv6-only corner with NAT64. Each experiment is one script that
prints its steps and saves a Markdown report with a summary table to `results/`.

The measurements on a real A1 line (the paper's case study), with their guide, scripts and
results, are in [`a1-real-link/`](a1-real-link/README.md).

| # | Script | What it shows | Paper chapter |
|---|---|---|---|
| 0 | `check-isolation.sh` | the lab cannot reach the real internet | 5 (method) |
| 1 | `10-translation.sh` | two NAT layers (NAT444): 192.168.1.10 → 100.64.0.11 → 198.51.100.254 | 3, 5 |
| 2 | `20-port-allocation.sh` | shared dynamic port block vs deterministic per-subscriber blocks, port exhaustion | 3, 4 |
| 3a | `30-inbound.sh` | port forwarding works with a public IPv4 and fails behind CGN | 4 |
| 3b | `31-nat-behaviour.sh` | mapping and filtering behaviour (RFC 4787), "symmetric" NAT | 3, 4 |
| 3c | `32-hairpin.sh` | two subscribers of the same CGN reaching each other | 4 |
| 4 | `40-logging.sh` | log volume: per-connection logs vs deterministic mapping (RFC 7422) | 3 |
| 5 | `50-nat64.sh` | IPv6-only client reaches an IPv4 server via DNS64 + NAT64 | 6 |

---

## 1. Before you start

**Run it inside a VM** and take a snapshot first. The lab does not change the VM's network
settings, but a snapshot makes rollback trivial.

Requirements in the VM:

- Linux with Docker Engine **28 or newer** and the Compose plugin **2.33 or newer**.
  Check with `docker version` and `docker compose version`. Older versions reject two settings
  the lab uses (`gateway_mode_ipv4` on the networks, and `enable_ipv4: false` for stage 5).
- Internet access for the first build only (it downloads `debian:bookworm-slim`, about 30 MB of
  Debian packages, and `coredns/coredns:1.11.3` for stage 5). About 500 MB of disk.
- For stage 5 only: IPv6 enabled in the VM's kernel (the default on Ubuntu/Debian) and
  `/dev/net/tun` present (`ls -l /dev/net/tun`).
- The subnets 192.168.1.0/24, 192.168.2.0/24, 192.168.3.0/24, 100.64.0.0/24 and 198.51.100.0/24
  must not already be used by the VM itself (`ip -4 addr`). If one is, Docker stops with
  "Pool overlaps with other one on this address space"; see Troubleshooting.

Get the code:

```bash
git clone https://github.com/hristijanpetreski/nsd-cgnat.git
cd nsd-cgnat
```

All scripts are run from the repository root with `bash scripts/<name>.sh`, so file
permissions don't matter.

---

## 2. Topology

```
 household A (NAT444)                        operator                    "internet"
 a1 192.168.1.10 ─┐
                  ├─ lan1 ─ cpe1 ─┐
 a2 192.168.1.11 ─┘  .254   100.64.0.11 ─┐                          ┌─ server  198.51.100.200
                                         ├─ access ─ cgn ─ inet ────┤
 household B (NAT444)                    │ 100.64.0.0/24  .254  .254├─ server2 198.51.100.201
 b1 192.168.2.10 ── lan2 ─ cpe2 ─────────┘ (RFC 6598)               │
                    .254  100.64.0.12                               │
 household C (own public IPv4, single NAT)                          │
 c1 192.168.3.10 ── lan3 ─ cpe3 ────────────────────────────────────┤ 198.51.100.13
                    .254                                            │
 IPv6-only corner (stage 5)                                         │
 v6c fd00:64::10 ── v6net ─ nat64 (tayga + NAT44) ──────────────────┘ 198.51.100.64
 dns64 fd00:64::53 (CoreDNS)   fd00:64::254
```

| Network | Subnet | Role |
|---|---|---|
| lan1, lan2, lan3 | 192.168.1-3.0/24 | home networks (RFC 1918 private space) |
| access | 100.64.0.0/24 | between home routers and the CGN; RFC 6598 shared address space |
| inet | 198.51.100.0/24 | stands for the internet; RFC 5737 documentation block, so never a real address |
| v6net | fd00:64::/64 | IPv6-only access network (unique local addresses) |

The CGN's single public address is **198.51.100.254**. Household C's router has its own
public address 198.51.100.13, which is how most homes worked before CGN.

Every node runs the same image (`image/Dockerfile`, Debian with `nftables`, `conntrack`,
`iproute2`, `python3`, `tcpdump`, `tayga`, ...). What a node does is decided by its role
script in `lab/roles/`, mounted read-only at `/lab`:

| Role script | Used by | What it does |
|---|---|---|
| `client.sh` | a1, a2, b1, c1 | sets the default route to the home router |
| `cpe.sh` | cpe1-3 | NAT #1: `masquerade` towards the WAN, a stateful firewall, optional port forward 8080 |
| `cgn.sh`, `cgn-mode.sh` | cgn | NAT #2: `snat` of 100.64.0.0/10 to 198.51.100.254; the mode script switches allocation |
| `cgn-portfwd.sh` | cgn | static port forward 198.51.100.254:20080 → a1:8080, optionally with hairpinning |
| `server.sh` | server, server2 | runs `lab/tools/labsrv.py`, which tells each client the address it arrived from |
| `nat64.sh`, `v6client.sh` | nat64, v6c | stage 5 |

### How the lab is kept away from your real network

- Nothing is published to the host (no `ports:` anywhere).
- Docker does not NAT lab traffic out of the VM (`enable_ip_masquerade: "false"` on every network).
- Docker gives each container a default route through the host (x.x.x.1). Every role script
  deletes it and installs the lab's own route instead, so no packet is ever handed to the host.
- `scripts/check-isolation.sh` proves it: it lists every container's default route and checks
  that `ping 1.1.1.1` fails from all of them.

Why the networks are not `internal: true`: on hosts where the kernel module `br_netfilter` is
loaded, Docker's rules for internal networks (and its "direct routing" protection) drop every
forwarded packet whose address is outside that network's own subnet. A routed lab is made of
exactly such packets, so traffic stopped at the first router. `gateway_mode_ipv4:
nat-unprotected` turns that protection off for these networks only; with masquerading off and
no route to the host it opens nothing.

---

## 3. Start the lab

```bash
bash scripts/00-up.sh
```

What it does:

1. `docker build -t cgnat-lab:1 --label lab=cgnat-lab image/` builds the node image. The label
   lets the clean-up script find it later.
2. `docker compose up -d` creates the five networks and ten containers of stages 1-4. Stage 5
   containers are in the Compose profile `nat64` and start only in stage 5.
3. Waits until every node logs `ready`, prints the list, then runs `check-isolation.sh`.

Expected end of the output:

```
| a1 | default via 192.168.1.254 dev eth0 | unreachable (good) |
...
| server2 | none | unreachable (good) |

Result: PASS, no lab container can leave the lab.
```

Useful commands while the lab runs (run them from the repository root):

| Command | What it does |
|---|---|
| `docker compose ps` | lists the lab containers and their state |
| `docker compose logs cgn` | shows what a node printed when it started |
| `docker compose exec a1 bash` | opens a shell inside a1; `exit` leaves it |
| `docker compose exec cgn nft list ruleset` | shows the CGN's firewall and NAT rules |
| `docker compose exec cgn conntrack -L` | lists the CGN's current translations (one line per connection: the original tuple, then the reply tuple, which holds the public address and port) |
| `docker compose exec cgn conntrack -E` | streams translations live as they are created and deleted; Ctrl+C stops it |
| `docker compose exec cgn tcpdump -ni any port 80` | watches packets passing through the CGN |
| `docker compose exec cgn sh /lab/roles/cgn-mode.sh deterministic` | switches the CGN mode by hand (`basic`, `dynamic`, `deterministic`, `random`) |

To run every IPv4 experiment in one go: `bash scripts/run-all.sh` (add `--with-nat64` to
include stage 5). Each report lands in `results/`, overwriting the previous run.

---

## 4. Experiments

The expected results for experiments 1 to 4 below are from a run on 2026-12-13 in Claude's
cloud environment (Docker 29.10.1, stand-in image). The full lab, with the Debian image from
`image/Dockerfile`, was then run on 2026-12-17 on a Debian VM (Docker 29.10.2): experiments
0 to 4 gave the same results apart from kernel-chosen port numbers, and experiment 5 passed.
Those reports are in `results/`. Port numbers will differ on your machine; the patterns
should not.

### Experiment 1: two-layer translation (NAT444)

```bash
bash scripts/10-translation.sh
```

Steps and what each command does:

1. `traceroute -n 198.51.100.200` on a1: lists every router on the way. Expect three hops:
   `192.168.1.254` (cpe1), `100.64.0.254` (cgn), `198.51.100.200` (server).
2. `curl http://198.51.100.200/` on a1, b1 and c1: the server answers with the source address
   it saw. a1 and b1 both appear as 198.51.100.254, c1 as its own 198.51.100.13.
3. `conntrack -L -p udp --orig-src 192.168.1.10` on cpe1 and `--orig-src 100.64.0.11` on cgn:
   the same flow in both NAT tables. In each line the first `src=... dst=...` is the packet as
   it arrived; the second, after `[UNREPLIED]` or the flags, is what replies must look like, so
   its `dst=` is the translated address.

Expected summary (my run):

| subscriber | private address | after CPE | after CGN (seen by server) | NAT layers |
|---|---|---|---|---|
| a1 | 192.168.1.10 | 100.64.0.11 | 198.51.100.254:53876 | 2 |
| b1 | 192.168.2.10 | 100.64.0.12 | 198.51.100.254:35738 | 2 |
| c1 | 192.168.3.10 | 198.51.100.13 | 198.51.100.13:49694 | 1 |

Two households share one public address. In basic mode Linux keeps the client's source port
whenever it is free, so the port also survives both layers (visible in the conntrack lines).

### Experiment 2: port allocation and exhaustion

```bash
bash scripts/20-port-allocation.sh        # about 1 minute
```

The CGN has one public address. To make exhaustion visible the port budget is scaled down
to **100 ports per block** (RFC 7422's own example gives each address 4032 ports).

| Mode | NAT rule on the CGN |
|---|---|
| `dynamic` | every subscriber shares the block 1024-1123 |
| `deterministic` | subscriber 100.64.0.h always gets ports 1024+(h-1)·100 … +99: cpe1 (.11) 2024-2123, cpe2 (.12) 2124-2223. Rules come from `lab/tools/detmap.py`. |

For each mode the script runs `lab/tools/burst.py`, which opens many TCP connections at once
to the server's port 81 (the server keeps them open) and reports how many connected and which
public ports the server saw:

- A: a1 opens 150 connections and holds them for 25 s;
- B, while A holds: b1 (another household) opens 10 to the same server:81;
- C: b1 opens 10 to a different server (server2:81);
- D: a2 (a1's housemate, behind the same cpe1) opens 10 to server:81.

Expected summary (my run):

| CGN mode | step | connected | failed | public ports used |
|---|---|---|---|---|
| dynamic | A: a1 x150 → server:81 | 100 | 50 | 1024-1123 |
| dynamic | B: b1 x10 → server:81 | 0 | 10 | - |
| dynamic | C: b1 x10 → server2:81 | 10 | 0 | 1048-1101 |
| dynamic | D: a2 x10 → server:81 | 0 | 10 | - |
| deterministic | A: a1 x150 → server:81 | 100 | 50 | 2024-2123 |
| deterministic | B: b1 x10 → server:81 | 10 | 0 | 2152-2220 |
| deterministic | C: b1 x10 → server2:81 | 10 | 0 | 2124-2203 |
| deterministic | D: a2 x10 → server:81 | 0 | 10 | - |

How to read it:

- Dynamic: one heavy user (a1) takes every port and starves other households (B). RFC 6888
  REQ-4 requires a CGN to support per-subscriber port limits for this reason.
- Deterministic: a1 still hits its own limit, but b1 is unaffected. a2 fails because the limit
  is per CPE address, so per household, not per device.
- C succeeds even in dynamic mode: Linux tracks each connection by its full 5-tuple, so the same
  public port can be reused towards a different destination. Exhaustion is per destination.
- Failed connections are a timeout: when no port is free the CGN drops the packet, which is what
  RFC 6888 REQ-11 requires.

### Experiment 3a: inbound connections and port forwarding

```bash
bash scripts/30-inbound.sh
```

Both c1 and a1 run a small web server on port 8080, and both home routers forward port 8080
to them (`cpe.sh` adds an nftables `dnat` rule). The server, standing for "the internet",
then tries to connect. `lab/tools/tcpcheck.py` reports why a connection fails.

Expected summary (my run):

| test | target | needs | result |
|---|---|---|---|
| 1 | c1 via 198.51.100.13:8080 | subscriber's own forward on cpe3 | reached |
| 2 | a1 via 198.51.100.254:8080 | subscriber's own forward on cpe1 | failed: refused (a TCP reset came back: nothing listens there) |
| 3 | a1 via 100.64.0.11:8080 | route to shared address space | failed: network unreachable (no route) |
| 5 | a1 via 198.51.100.254:20080 | forward on cpe1 + operator's forward on the CGN | reached |

The subscriber did the same thing in tests 1 and 2. Behind CGN it is not enough: the public
address belongs to the CGN, and 100.64.0.0/10 is not routed on the internet (RFC 6598). Only
the operator can open the path (test 5, `cgn-portfwd.sh on`). RFC 6888 REQ-9 asks CGNs to offer
subscribers a protocol for this, such as PCP (RFC 6887).

### Experiment 3b: mapping and filtering behaviour

```bash
bash scripts/31-nat-behaviour.sh
```

`lab/tools/natprobe.py` does what RFC 5780 describes, with a simpler JSON protocol instead of
the STUN wire format:

- mapping test: one UDP socket sends to server:3478, server:3479 and server2:3478, and each
  server reports the public address it saw. Same address three times = endpoint-independent
  mapping (EIM).
- filtering test: the client contacts only server:3478 and asks for a reply from the same
  IP and port, from the same IP on another port, and from another IP (server2). What gets
  through decides the filtering type.

It runs from three places: c1 (home NAT only), cpe1 (CGN only) and a1 (both), with the CGN in
`basic`, `deterministic` and `random` (`snat ... fully-random`) modes.

Expected summary (my run):

| vantage point | CGN mode | public ports seen | mapping (RFC 4787 4.1) | filtering (RFC 4787 5) |
|---|---|---|---|---|
| c1 (home NAT only) | n/a | 58925, 58925, 58925 | EIM | address-and-port-dependent (APDF) |
| cpe1 (CGN only) | basic | 49372, 49372, 49372 | EIM | APDF |
| a1 (home NAT + CGN) | basic | 52036, 52036, 52036 | EIM | APDF |
| cpe1 (CGN only) | deterministic | 2064, 2064, 2064 | EIM | APDF |
| a1 (home NAT + CGN) | deterministic | 2032, 2032, 2032 | EIM | APDF |
| cpe1 (CGN only) | random | 34446, 57168, 41473 | address-and-port-dependent ("symmetric") | APDF |
| a1 (home NAT + CGN) | random | 65297, 10903, 34418 | address-and-port-dependent ("symmetric") | APDF |

RFC 4787 REQ-1 requires EIM; Linux meets it in the basic and deterministic modes and breaks it
with random port allocation, which is the classic "symmetric NAT" that defeats peer-to-peer
hole punching. Filtering is APDF everywhere: Linux conntrack only accepts replies from the exact
address and port that was contacted. RFC 6888 REQ-7 recommends endpoint-independent filtering
for CGNs instead.

### Experiment 3c: hairpinning

```bash
bash scripts/32-hairpin.sh
```

1. UDP: b1 opens a mapping (learns its public address from the server) and listens. a1, behind
   the same CGN, and c1, outside it, each send 3 packets to that public address.
2. TCP: with the CGN's static forward 198.51.100.254:20080 → a1, b1 connects to it, first
   without and then with hairpin rules (`cgn-portfwd.sh hairpin`: a second `dnat` for traffic
   arriving from the access side, plus `snat` to the public address so a1's replies come back
   through the CGN).

Expected summary (my run):

| case | sender | result |
|---|---|---|
| UDP to b1's dynamic mapping 198.51.100.254:38110 | a1 (same CGN) | not received (0/3) |
| UDP to b1's dynamic mapping 198.51.100.254:38110 | c1 (outside, never contacted by b1) | not received (0/3) |
| TCP to static forward, CGN without hairpin rules | b1 (same CGN) | failed |
| TCP to static forward, CGN with hairpin rules | b1 (same CGN) | reached, a1 saw 198.51.100.254:37150 |

RFC 4787 REQ-9 requires hairpinning. Plain Linux NAT does not do it for dynamic mappings: the
CGN treats a1's packet as addressed to itself (the report shows it in the CGN's conntrack
table with destination 198.51.100.254). c1's packets are dropped by the filtering from
experiment 3b. Hairpinning only works where the operator builds it, as in part 2, and a1 then
sees the CGN's public address as the source, the behaviour REQ-9 asks for.

### Experiment 4: logging volume

```bash
bash scripts/40-logging.sh       # N=100 M=50 by default: N TCP + M UDP flows per subscriber
```

1. CGN in `basic` mode. `conntrack -E -e NEW -o timestamp` runs inside the CGN and writes one
   line per new translation, which is what a per-flow CGN log contains.
2. a1 and b1 run `lab/tools/workload.py`: 100 short HTTP connections and 50 UDP queries each.
3. `lab/tools/logstats.py` counts the events and bytes, and rewrites each event as a compact
   line without the destination (RFC 6888 REQ-12: a CGN SHOULD NOT log destinations).
4. CGN in `deterministic` mode: `detmap.py table` prints the complete mapping for all 254
   possible subscribers. That table is the entire record; `detmap.py reverse` then finds the
   subscriber behind a public address and port with arithmetic alone.

Expected summary (my run):

| method | records | bytes | bytes per record |
|---|---|---|---|
| per-flow, raw conntrack event | 300 | 53,800 | 179.3 |
| per-flow, compact line without destination | 300 | 21,000 | 70.0 |
| deterministic mapping table (all 254 subscribers, independent of traffic) | 254 | 9,873 | 38.9 |

The report also extrapolates with RFC 7422's figure of about 33,000 connections per household
per day (raw: about 5.9 MB per subscriber per day; RFC 7422 itself reports about 150 bytes per
message and about 5 MB per subscriber per day from its lab). The extrapolation is an estimate
built on that assumption, not a measurement.

### Experiment 5: IPv6-only client, DNS64 + NAT64

```bash
bash scripts/50-nat64.sh
```

This starts the `nat64` profile: `nat64` (tayga plus an nftables masquerade), `dns64` (CoreDNS
with the dns64 plugin) and `v6c`, a client with IPv6 only.

Why tayga and not Jool: Jool is faster but is a kernel module that would have to be compiled and
loaded into your VM's kernel, which the clean-up could not fully undo. Tayga runs in user space
inside the container and only needs `/dev/net/tun`. Tayga translates statelessly (RFC 7915),
giving each IPv6 client an address from its private pool 192.168.255.0/24; the nftables
`masquerade` after it makes the whole box behave like a stateful NAT64 (RFC 6146).

What the script runs on v6c, and what to expect:

| Command | Expected |
|---|---|
| `ip -br addr` | only IPv6 addresses (fd00:64::10 and a link-local fe80::) |
| `dig +short AAAA server.lab` | `fd00:6464::c633:64c8`, i.e. 198.51.100.200 (hex c6.33.64.c8) inside the lab's network-specific prefix fd00:6464::/96 (RFC 6052), synthesized by DNS64 (RFC 6147) |
| `ping -6 -c 3 server.lab` | replies from fd00:6464::c633:64c8 |
| `curl http://server.lab/` | `client=198.51.100.64:<port> server=server`: the IPv4 server only ever sees the NAT64 box |
| `traceroute -6 -n server.lab` on v6c, `cat /var/lib/tayga/dynamic.map` and `conntrack -L -p tcp` on nat64 | the path, the IPv6 → pool mapping, and the NAT44 step |

Verified on 2026-12-17 (Debian VM, Docker 29.10.2): ping 3/3 to `fd00:6464::c633:64c8`, the
server saw `198.51.100.64`, and conntrack on nat64 showed the pool address `192.168.255.114`
being masqueraded. `dynamic.map` may still show only its comment header, because tayga writes
that file to disk only every few minutes; the conntrack entry shows the pool address anyway.

**Why the lab does not use the well-known prefix 64:ff9b::/96.** RFC 6052 (section 3.1) says
the well-known prefix MUST NOT be used to represent non-global IPv4 addresses, and the lab's
"internet" 198.51.100.0/24 is a documentation block (TEST-NET-2, RFC 5737). Tayga enforces
this and answers with ICMPv6 "no route", so the first VM run failed at exactly this point. The
Debian tayga (0.9.2) has no option to switch the check off, and it refuses the RFC 8215
local-use prefix 64:ff9b:1::/48 as a reserved address. The lab therefore uses
fd00:6464::/96, a network-specific prefix (RFC 6052, section 2.2) taken from the unique local
address range fd00::/8 (RFC 4193). A real operator translating to public IPv4 addresses would
normally use 64:ff9b::/96.

---

## 5. Clean up

```bash
bash scripts/99-cleanup.sh
```

What it does:

1. `docker compose --profile nat64 down --volumes --remove-orphans` stops and deletes every lab
   container (all profiles), the six networks (and with them the host bridges and the iptables
   rules Docker added for them) and any volumes.
2. `docker image rm cgnat-lab:1` deletes the lab image.
3. `docker image rm coredns/coredns:1.11.3 debian:bookworm-slim` deletes the images the lab
   pulled. Use `--keep-base` if you use `debian:bookworm-slim` for something else.
4. Only with `--all`: `docker builder prune --all --force` empties Docker's build cache. That
   cache is shared with every other image you build, so it is opt-in.
5. Verification: lists anything left with the Compose project label `cgnat-lab`, images with
   the label `lab=cgnat-lab`, the two base images, and any host interface still holding a lab
   gateway address.

Expected end of the output:

```
== Verification
   OK   containers
   OK   networks
   OK   volumes
   OK   lab images
   OK   base images
   OK   host bridges for the lab subnets

Clean: nothing from the lab is left in Docker.
```

What stays: the kernel modules the lab caused to load (for example `nf_nat`, `tun`) stay
loaded until the VM reboots. They are part of the stock kernel and do nothing on their own.
Reverting the VM snapshot removes even that.

---

## 6. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `Pool overlaps with other one on this address space` | The VM already uses one of the lab subnets. Show it with `ip -4 addr` and tell me which one; the addresses would need to change in `compose.yaml` and the scripts. |
| `invalid gateway mode` or an unknown option `enable_ipv4` | Docker or Compose is older than required (section 1). |
| `ping` between hops fails right after `up` | A node may still be starting. Run `docker compose logs` and check that all print `ready`. |
| Stage 5: `nat64` exits with an error about `/dev/net/tun` | The VM has no TUN device: `sudo modprobe tun`. |
| Stage 5: network creation fails mentioning IPv6 | IPv6 is disabled in the VM (`cat /proc/sys/net/ipv6/conf/all/disable_ipv6` prints 1). |
| A script says "The lab is not running" | Start it with `bash scripts/00-up.sh`. |

---

## 7. Files

```
compose.yaml              all containers and networks
image/Dockerfile          the node image (Debian bookworm-slim + tools)
lab/lib.sh                helpers for role scripts (find an interface by address, drop Docker's route)
lab/roles/*.sh            what each node does at start, plus cgn-mode.sh and cgn-portfwd.sh
lab/tools/labsrv.py       server: reports the client's address (HTTP 80, held TCP 81, UDP 3478/3479)
lab/tools/natprobe.py     mapping / filtering / hairpin probe (RFC 4787, RFC 5780 method)
lab/tools/burst.py        many simultaneous TCP connections, reports public ports used
lab/tools/workload.py     ordinary traffic for the logging experiment
lab/tools/logstats.py     measures a conntrack event log
lab/tools/detmap.py       deterministic mapping: nftables rules, table, forward and reverse lookup
lab/tools/tcpcheck.py     says why a TCP connection failed
lab/nat64/tayga.conf      NAT64 translator configuration
lab/nat64/Corefile        DNS64 server configuration
scripts/                  one script per experiment, plus 00-up, run-all, check-isolation and 99-cleanup
results/                  the Markdown reports
a1-real-link/             guide, scripts and results of the measurements on a real A1 line
```

## 8. References

- RFC 1918: Address Allocation for Private Internets.
- RFC 4787: NAT Behavioral Requirements for Unicast UDP (mapping 4.1, filtering 5, hairpinning 6; REQ-1, REQ-8, REQ-9).
- RFC 5737: IPv4 Address Blocks Reserved for Documentation (198.51.100.0/24).
- RFC 5382: NAT Behavioral Requirements for TCP (REQ-5, idle timeout of at least 2 h 4 min; used in a1-real-link/).
- RFC 5780: NAT Behavior Discovery Using STUN.
- RFC 4193: Unique Local IPv6 Unicast Addresses (fd00::/8, used for the lab's NAT64 prefix).
- RFC 6052: IPv6 Addressing of IPv4/IPv6 Translators (well-known prefix 64:ff9b::/96, section 2.1; network-specific prefixes, section 2.2; restriction on non-global IPv4, section 3.1).
- RFC 6146: Stateful NAT64.
- RFC 6147: DNS64.
- RFC 6598: IANA-Reserved IPv4 Prefix for Shared Address Space (100.64.0.0/10).
- RFC 6887: Port Control Protocol (PCP).
- RFC 6888: Common Requirements for Carrier-Grade NATs (REQ-4, REQ-7, REQ-9, REQ-11, REQ-12).
- RFC 7422: Deterministic Address Mapping to Reduce Logging in Carrier-Grade NAT Deployments.
- RFC 7915: IP/ICMP Translation Algorithm.
- RFC 8215: Local-Use IPv4/IPv6 Translation Prefix (64:ff9b:1::/48).
