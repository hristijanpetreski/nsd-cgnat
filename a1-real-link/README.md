# A1 real-link CGNAT measurements

Measurements of the carrier-grade NAT on a real residential line (A1 Makedonija, cable
according to the subscriber, plan 100/5 Mbit/s), done on 2026-12-16 and 2026-12-17 as the
case study for the seminar paper. The Docker lab in the rest of this repository shows how a
CGN behaves in principle; this folder shows what one real operator's CGN does.

Everything is measured from outside A1's network. What it says about A1's CGN is inferred from
what a test server and the client see, not read from A1's equipment.

## Setup

```
test PC (Arch) --LAN--> UniFi UDR7 --WAN2--> A1 CGN --internet--> test server (a1srv.py)
MacBook        --LAN--> UniFi UDR7 --WAN1--> primary ISP (no CGN) --> same test server
```

- The PC was sent out through WAN2 (A1) with a UniFi policy route for that device only, with
  the kill switch on. The MacBook stayed on the primary link and gave the baseline, so the
  UDR7's own NAT behaviour can be told apart from A1's.
- The test server was a temporary DigitalOcean droplet in Frankfurt (smallest size, Ubuntu).
  The guide was written for Hetzner; any VM with a public IPv4 works. Two droplets were used
  (the first was deleted overnight), and both have been destroyed since.

## Files

| file | what it is | where it runs |
|---|---|---|
| `GUIDE.md` | the full step-by-step guide (phases 0 to 7, tests 1 to 11, results sheet, clean-up) | read first |
| `scripts/a1srv.py` | test server: tells each client its public IP:port, sends late replies for the timeout tests (TCP 8080/8081, UDP 5000/5001) | server |
| `scripts/a1cli.py` | test client: mapping, filtering, UDP/TCP port allocation, UDP/TCP idle timeouts | PC, Mac |
| `scripts/droplet-userdata.sh` | installs a1srv and an iperf3 server as systemd services; paste as "User data" when creating the VM, or run as root | server |
| `scripts/droplet-setup.sh` | the same set-up as one block to paste into an SSH session on an existing VM | server |
| `scripts/droplet-oneliner.txt` | `droplet-userdata.sh`, gzipped and base64-encoded into one line for a web console that mangles long pastes | server |
| `scripts/run-phase4.sh` | phase 4 in one run: tests 7, 8 (two runs), 9a, 9b (30 min), 10; about 35 min | PC over A1 |
| `scripts/run-phase4b.sh` | second session: 9b for 2 h 5 min, mapping recheck (a1cli x3, stunclient x2), port run 2, iperf3 | PC over A1 |
| `scripts/mac-baseline.sh` | phase 6 baseline on the primary link, self-contained (writes its own copy of a1cli.py) | MacBook |
| `results/results.md` | the results, test by test with times | |

To check the one-liner against the readable script:

```bash
cut -d' ' -f2 scripts/droplet-oneliner.txt | base64 -d | gunzip | diff - scripts/droplet-userdata.sh
```

## Running it again

No real address is stored in this folder. The scripts read them from a `.env` file that git
ignores:

```bash
cd a1-real-link
cp .env.example .env
nano .env                          # fill in SERVER_IP, and optionally your public IPs
bash scripts/run-phase4b.sh        # PC, A1 route on
bash scripts/mac-baseline.sh       # Mac on the primary link (or pass the IP as an argument)
```

| variable | needed | what it is |
|---|---|---|
| `SERVER_IP` | yes | public IPv4 of the test server running `a1srv.py` (the guide calls it `HETZNER_IP`) |
| `A1_PUBLIC_IP` | no | your public IPv4 on A1; the PC runners warn if the server sees another address (route off) |
| `PRIMARY_PUBLIC_IP` | no | the same for the Mac baseline on the primary link |

An IP given as the first argument wins over `SERVER_IP`, and `A1_ENV=/path/to/file` points the
scripts at another env file. The runners write a dated folder next to themselves
(`scripts/phase4-*/`, `scripts/phase4b-*/`) with one file per test and an `ALL.txt` that joins
them; `mac-baseline.sh` writes to `~/a1test-mac/`. Those outputs contain your real addresses,
so the folders are git-ignored; mask the addresses before copying results into
`results/results.md`.

The measurements also used `stunclient` (from the `stuntman` package) against public STUN
servers, `curl`, `traceroute`, `mtr`, `whois`, `dig`, `ping` and `iperf3`; the guide lists the
exact commands.

## Main findings

Each line comes from `results/results.md`, where the numbers, times and caveats are.

| property | A1 (through UDR7 + CGN) | primary (UDR7 only) | attributed to |
|---|---|---|---|
| WAN address of the router | in 100.64.0.0/10 (RFC 6598) | public | A1 CGN |
| mapping (RFC 4787) | address-and-port-dependent ("symmetric") | endpoint-independent, port kept | A1 CGN |
| filtering | address-and-port-dependent | address-and-port-dependent | UDR7 already |
| port allocation | sequential counter shared by UDP and TCP, local port never kept (0/200) | local port kept (100/100) | A1 CGN |
| port block | about 1024 ports per subscriber (22528-23551 observed with wrap-around; lower edge inferred) | n/a | A1 CGN |
| UDP idle timeout | 90-120 s (RFC 4787 REQ-5 asks for at least 2 min) | 120-180 s | A1 CGN |
| TCP idle timeout | 15-30 min, dropped silently (RFC 5382 REQ-5 asks for at least 2 h 4 min) | 1 h to 2 h 5 min | A1 CGN |
| IPv6 | none offered on the WAN | none | A1 (and primary ISP) |
| throughput | 96.7-97.9 down / 4.9-5.0 up Mbit/s, matches the plan | not measured | plan rate limit, no visible CGN cost |

Open points, also in `results/results.md`:

- `stunclient --mode full` reported endpoint-independent mapping over A1 three times, while
  a1cli and two `stunclient --localport` runs showed address-dependent mapping. The full-mode
  verdict is not trusted; why it differs was not determined.
- The public IP changed once (within about 12 hours), against the subscriber's usual
  observation that it stays for days or weeks. The background IP logger (test 5) was not run.
- Test 11 (inbound port forward on WAN2) was not run.

## Where the results came from

All measurements were run by the subscriber on their own PC, MacBook and test server. The
outputs were pasted into the chat and recorded in `results/results.md` by Claude, with the
interpretation next to each result. The raw output files (`ALL.txt` and the per-test files)
were not kept as files, so `results.md` is the record. Real addresses in it are replaced by
placeholders (listed at its top); ports, the AS number and the whois netname are unchanged.
The home ULA prefix, the router's link-local address, the reverse-DNS name and the
geolocated city were left out.

## Clean-up

See phase 7 in `GUIDE.md`: remove the UniFi policy route (and the test 11 port forward, if
made), destroy the test server, and on the PC remove only the packages installed for the tests
(`sudo pacman -Rns` with the ones from phase 0 you didn't already have).
