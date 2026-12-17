# A1 CGNAT measurements (user-run, raw notes)

Real addresses are replaced by placeholders: A1_WAN_IP (the router's WAN2 address, inside 100.64.0.0/10), A1_PUBLIC_IP_1 and A1_PUBLIC_IP_2 (the two public IPv4 addresses A1's CGN used, in the same /24), PRIMARY_PUBLIC_IP (primary link), SERVER_IP_1 and SERVER_IP_2 (the two test servers), PC_LAN_IP and ROUTER_LAN_IP (home LAN, RFC 1918), A1_FIRST_HOP (A1's first router, an RFC 1918 address). Ports, AS number and netname are unchanged.

## 2026-12-16 ~03:45 Europe/Skopje — tests 1 and 2 over A1 (WAN2, UDR7 policy route, kill switch on)
- Test 1: UDR7 A1 WAN address A1_WAN_IP (inside RFC 6598 100.64.0.0/10). `curl -4 ifconfig.me` = A1_PUBLIC_IP_1; whois netname MK-A1MK-CGN.
- Test 2 (traceroute -n -4 1.1.1.1 / mtr -r -c 30): 1 ROUTER_LAN_IP (UDR7, 0.4 ms); 2 A1_FIRST_HOP (A1, ~7 ms avg); 3-6 no reply (100% loss); 7 78.157.16.221 (~12.7 ms); 8 10.10.193.45 (~14 ms); 9 185.1.121.114 (~15.6 ms); 10 1.1.1.1 (~13.4 ms avg). tracepath: same hops, pmtu 1500, 1.1.1.1 never answered its probes.
- Notes: A1 next hop A1_FIRST_HOP answers from an RFC 1918 address while the WAN is in 100.64/10. Owners of 78.157.16.221 / 185.1.121.114 not checked.
- Test 4 (03:49): `curl -6 ifconfig.me` -> curl (7) could not connect after 43 ms. Not yet known whether A1 WAN has IPv6 or the PC/LAN just has no IPv6 (pending router WAN2 IPv6 + `ip -6 addr`/`ip -6 route` on PC).
- Test 4 follow-up (2026-12-17 ~01:17): PC enp5s0 has only a ULA address (plus a Tailscale ULA), no global IPv6; disable_ipv6=0; default route via RA from the UDR7 (its link-local address). `ping -6 2606:4700:4700::1111` -> "Destination unreachable: No route" from the router's ULA address. So the router itself has no IPv6 route out. Still pending: UniFi A1 WAN IPv6 Connection setting (DHCPv6 test) to tell whether A1 offers IPv6.
- Test 4 result (2026-12-17 ~01:30): user set IPv6 Connection = DHCPv6 on both WANs (A1 and primary) on the UDR7; neither WAN received an IPv6 address or prefix. Finding: A1's CGNAT link offers no native IPv6 to the customer router, so there is no IPv6 path around the CGN on this link (primary ISP also no IPv6).

## 2026-12-17 ~01:36 Europe/Skopje — tests 3 and 6 over A1
- Test 3 (stunclient, Arch AUR stuntman): Google STUN binding: local PC_LAN_IP:33348 -> mapped A1_PUBLIC_IP_1:28507. stunprotocol.org full mode: local PC_LAN_IP:60105 -> mapped A1_PUBLIC_IP_1:28509; Mapping = Endpoint Independent; Filtering = Address and Port Dependent. Note: two consecutive sessions got ports 28507, 28509 (no port preservation; close sequential values, single sample).
- Test 6: ipinfo: hostname under cabletel.com.mk built from the IP (ctel-<a-b-c-d>), geolocated to an MK city other than the subscriber's, org AS43612 A1 Makedonija DOOEL Skopje. whois: netname MK-A1MK-CGN, country MK, an A1 /18 route, mnt-by ROUTE-MK. dig -x: a hostname under cabletel.com.mk built from the IP (ctel-<a-b-c-d>). Spamhaus check not done yet.
- Test 6 Spamhaus (01:39): A1_PUBLIC_IP_1 has 1 listing, Policy Blocklist (PBL) only ("Non-mail Emitting IPs"), standard for broadband/consumer ranges. No abuse listing (SBL/XBL/CSS) at that time.
- Test 5 (01:40): logger skipped. User's own long-term observation: the A1 public IP usually stays the same for days, sometimes weeks or over a month. Use as a stated observation in the paper, not a measurement. Paired-pooling one-off check (3 services at once) still to run.
- Test 5 paired-pooling check (01:40): ifconfig.me, api.ipify.org, icanhazip.com all saw A1_PUBLIC_IP_1 at the same moment. Consistent with paired pooling (RFC 4787 REQ-2), limited sample of 3 destinations.

## 2026-12-17 ~02:02 Europe/Skopje — server check (DigitalOcean droplet, Frankfurt, SERVER_IP_1)
- Server is a DigitalOcean droplet (lowest tier, Ubuntu 26.04, fra1) running a1srv as a systemd service, not Hetzner.
- `curl http://SERVER_IP_1:8080` from the PC over A1 -> A1_PUBLIC_IP_1:28661 (server sees A1 CGN address; source port 28661).

## 2026-12-17 02:10-02:17 Europe/Skopje — Phase 4 via run-phase4.sh (droplet SERVER_IP_1), stopped by user during the wait before port run 2
- Check: server saw A1_PUBLIC_IP_1:27889.
- Test 7 mapping (a1cli, one UDP socket, local 41230): server:5000 -> :27891, server:5001 -> :27892, Google STUN -> :27894, Cloudflare STUN -> :27895. Verdict printed: address-and-port-dependent mapping ("symmetric"). CONTRADICTS stunclient full mode at 01:36 (Endpoint Independent Mapping). Unresolved; to re-run both back to back, and run mapping on the primary link (Phase 6) to see whether the UDR7 contributes.
- Test 7 filtering: control reply received, reply from other port 5001 NOT received -> address-and-port-dependent filtering (agrees with stunclient).
- Test 8 run 1: UDP 50/50, one public IP, ports 27902-27956 (span 54), 0/50 kept local port, steps mostly +1 with a few +2. TCP right after: 27957-28010 (span 53), 0/50 kept, steps +1/+2. TCP continued from where UDP stopped -> one sequential counter shared across UDP and TCP. +2 steps = a port taken by other traffic in between (cause unknown: user's other traffic or other subscribers).
- Port observations across the session: 28507/28509 (01:36 STUN), 28661 (02:02), 27889-28010 (02:10). Hypothesis (unconfirmed): a per-subscriber block 27648-28671 (1024 ports, 27*1024..28*1024-1) used sequentially and wrapping around. Run 2 not done yet.
- Test 9a UDP idle timeout: ALIVE at 15,30,45,60,90 s; EXPIRED at 120,180,240,300 s -> timeout between 90 and 120 s on the path. Below RFC 4787 REQ-5 minimum (2 min), but the UDR7's own UDP conntrack timeout is in front of A1's; not attributable to A1 without the primary-link baseline (Phase 6).
- Test 10: ping droplet (Frankfurt) avg 48.539 ms, mdev 1.255, 0% loss; ping 1.1.1.1 avg 13.614 ms, mdev 1.593, 0% loss. iperf3 skipped (not installed on PC).
- Test 9b (TCP timeout, 30-min version) did not finish; user will run the full 2 h version later.

## 2026-12-17 ~14:29 Europe/Skopje — A1 public IP changed (user report)
- User reports the A1 public IPv4 is now A1_PUBLIC_IP_2 (was A1_PUBLIC_IP_1 at 01:36-02:17 the same night). Change happened within ~12 h, against the user's usual observation of days to over a month. Same /24 and same A1 /18 route (whois netname for A1_PUBLIC_IP_2 = MK-A1MK-CGN, checked by user 14:31; rDNS not checked). Cause unknown (pool reassignment, router/WAN reconnect, or CGN maintenance). Phase 4b check line should now show A1_PUBLIC_IP_2.

## 2026-12-17 ~14:50 Europe/Skopje — new droplet SERVER_IP_2 (DigitalOcean)
- `curl http://SERVER_IP_2:8080` over A1 -> A1_PUBLIC_IP_2:22777.
- Port 22777 is outside last night's hypothesised block 27648-28671. If blocks are 1024-aligned it falls in 22528-23551 (22*1024..23*1024-1). Consistent with a new port block assigned together with the new public IP; to check against port run 2.

## 2026-12-17 14:51-16:57 Europe/Skopje — Phase 4b via run-phase4b.sh (droplet SERVER_IP_2), A1 public IP A1_PUBLIC_IP_2
- Check: server saw A1_PUBLIC_IP_2:22816.
- Test 7 recheck, a1cli mapping x3 (one UDP socket each, 4 destinations): every try got a new public port per destination (22817/22819/22821/22823; 22824-22827; 22828/22830/22831/22832) -> address-and-port-dependent ("symmetric"), 3/3.
- Test 7 recheck, stunclient --mode full stunserver2025.stunprotocol.org x2, run right after: mapped 22834 and 22842; both report Endpoint Independent Mapping + Address and Port Dependent Filtering.
- So the contradiction is reproducible: a1cli (destinations: droplet 5000/5001, Google STUN 19302, Cloudflare STUN 3478) says symmetric 4/4 runs total; stunclient (RFC 5780 against one STUN server's primary/alternate IP:ports) says EIM 3/3 runs total. Cause not determined (candidates: CGN treats the STUN server's flows differently, or stunclient's behaviour test not detecting it). Mac baseline on the primary WAN to show whether the UDR7 contributes.
- Test 8 run 2: UDP 50/50 ports 22846-22897 (span 51, steps all +1 except one +3), TCP right after 22898-22954 (span 56, +1 mostly, a few +2/+3). 0/50 kept local port both. Again one counter shared by UDP and TCP, continuing from the mapping tests.
- Port block: every port seen on A1_PUBLIC_IP_2 (22777-22954 over ~2 h) lies in 22528-23551 (= 22*1024..23*1024-1). With last night's 27648-28671 on A1_PUBLIC_IP_1, this supports a 1024-port block per subscriber, changed together with the public IP. Still a hypothesis (2 blocks observed, wrap-around not seen).
- Test 9b TCP idle timeout (started 14:51:40, waits 300/900/1800/3600/7500 s): ALIVE at 300 and 900 s; EXPIRED (no data, no reset) at 1800, 3600, 7500 s -> established idle TCP dropped silently between 15 and 30 min. Far below RFC 5382 REQ-5 (>= 2 h 4 min). Silent drop (no RST) means applications only notice on next send or keepalive. Not yet attributable to A1 vs UDR7 until the Mac baseline.
- Test 10 throughput: skipped again (iperf3 not installed on PC).

## 2026-12-17 ~17:03 Europe/Skopje — Test 10 throughput (iperf3, PC over A1 -> droplet SERVER_IP_2, Frankfurt, 10 s each)
- Upload (PC -> droplet): 5.03 Mbit/s sender / 4.90 receiver, 0 retransmits, flat 5.24 Mbit/s per second (a few 4.19) -> looks like a hard rate shaper at ~5 Mbit/s.
- Download (-R, droplet -> PC): 97.9 sender / 96.7 Mbit/s receiver, 539 retransmits, flat ~98.6 Mbit/s -> looks like a ~100 Mbit/s cap (policer drops explain retransmits).
- Interpretation: figures match subscription rate limits, not CGN overhead; the A1 plan's advertised speeds not yet confirmed with user. Single 10 s run each.

## 2026-12-17 15:01-17:06 Europe/Skopje — Phase 6 baseline: MacBook on the primary WAN (same UDR7), droplet SERVER_IP_2 (mac-baseline.sh)
- Public IP PRIMARY_PUBLIC_IP (server and ifconfig.me agree). Not yet confirmed that this equals the UDR7 primary WAN address (i.e. no extra NAT upstream); 50/50 port preservation suggests a single Linux-style NAT.
- Mapping (a1cli x3): same public port for all 4 destinations and equal to the local port every time -> EIM with port preservation. So the UDR7 is EIM; the symmetric mapping seen over A1 (a1cli 4/4 runs) comes from A1's CGN. stunclient's EIM verdict over A1 remains unexplained.
- Filtering: other server port NOT received -> APDF already at the UDR7. So APDF over A1 cannot be attributed to the CGN alone (the router filters that way by itself).
- Ports: TCP 55476-55525 and UDP random 49202-65387, local port kept 50/50 both. Contrast with A1: 0/100 kept, strictly sequential shared counter -> CGN rewrites every port.
- UDP idle timeout: ALIVE up to 120 s, EXPIRED from 180 s -> UDR7/primary path keeps idle UDP 120-180 s. Over A1 it expired between 90 and 120 s, so the shorter A1 timer is A1's CGN; below RFC 4787 REQ-5 (>= 2 min).
- TCP idle timeout: ALIVE up to 3600 s, EXPIRED at 7500 s (no data, no reset) -> UDR7/primary keeps idle TCP 1 h to 2 h 5 min. Over A1 it died silently between 15 and 30 min -> A1's CGN; far below RFC 5382 REQ-5 (2 h 4 min). (Mac 7500 s expiry is not a violation proof: 7500 s > 7440 s minimum.)
- Latency: droplet avg 38.6 ms (A1 earlier: 48.5 ms to the other droplet SERVER_IP_1), 1.1.1.1 avg 15.6 ms (A1: 13.6 ms). Different droplets, times and possibly Mac on Wi-Fi, so only rough comparison.
- 2026-12-17 17:09: user confirms A1 plan is advertised 100 Mbit/s down / 5 Mbit/s up, on a copper line (not fibre). Measured 96.7-97.9 down / 4.9-5.0 up -> link runs at plan rate; no measurable CGN throughput cost.

## 2026-12-17 ~17:10 Europe/Skopje — mapping recheck with stunclient basic mode, fixed local port (PC over A1)
- `stunclient --localport 40000 stun.l.google.com 19302` -> A1_PUBLIC_IP_2:23549; immediately after `stunclient --localport 40000 stunserver2025.stunprotocol.org` -> A1_PUBLIC_IP_2:23551. Same local port, different destination -> different public port: address(-and-port)-dependent mapping, now confirmed with stunclient too. Agrees with a1cli; stunclient --mode full's "Endpoint Independent" verdict over A1 (3 runs) is therefore not trusted (reason not determined).
- 23551 is exactly the top of the hypothesised block 22528-23551 (22*1024..23*1024-1). Next allocations should wrap to ~22528 if the block hypothesis holds.
- 2026-12-17 17:11: user believes the A1 line is cable (coax, DOCSIS-type), not DSL; not 100% sure. rDNS cabletel.com.mk fits. Paper: state as 'cable (coax), per the subscriber' unless confirmed.

## 2026-12-17 ~17:12 Europe/Skopje — port block wrap-around check (stunclient basic x5, PC over A1)
- 5 consecutive bindings to stun.l.google.com: A1_PUBLIC_IP_2:22594, 22595, 22596, 22597, 22598.
- Previous allocation (~17:10) was 23551. The counter wrapped from the top of the block back to the low 22500s: direct evidence of a per-subscriber port block, used sequentially and wrapping. Observed range on A1_PUBLIC_IP_2: 22594-23551 (958 ports); upper edge 23551 observed exactly, lower edge 22528 inferred from 1024-alignment (22528-22593 presumably used by other traffic in between; not observed directly). Earlier on A1_PUBLIC_IP_1: ports 27889-28661, consistent with block 27648-28671. Block size 1024 strongly supported but lower edge not proven.
