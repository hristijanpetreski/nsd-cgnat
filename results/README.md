# Results

One Markdown report per experiment, written by the scripts in `../scripts/`. A new run
overwrites the report.

The reports committed here (00 to 40) were produced on 2026-12-13 in Claude's cloud
environment (Docker 29.10.1, Linux 6.18). That environment could not download Debian
packages, so the nodes ran a stand-in image based on `nicolaka/netshoot` (Alpine, with the
same tools: nftables, conntrack-tools, iproute2, python3, curl, dig, traceroute). The lab
files, rules and scripts were the same ones in this repository.

Experiment 5 (`50-nat64.md`) is missing because that environment's kernel has no IPv6.
It has to come from a run in the VM.
