# Results

One Markdown report per experiment, written by the scripts in `../scripts/`. A new run
overwrites the report.

The reports committed here (00 to 50) come from the full lab run on 2026-12-17 on a Debian
VM with 2 GB RAM (Docker 29.10.2, kernel 7.0.0-48-generic), using the image built from
`../image/Dockerfile`. Kernel-chosen port numbers differ from run to run; the patterns do not.

Two notes on `50-nat64.md`:

- It was produced after the NAT64 prefix was changed to fd00:6464::/96 (see the main
  README, experiment 5), but before two cosmetic script fixes. So its summary table still
  labels the prefix "well-known", and the pool row shows `###` (the header of tayga's
  `dynamic.map`, which tayga had not written yet). The pool address is in the conntrack
  output above the table: 192.168.255.114. The current script reads it from there.
- `dynamic.map` holding only comments is expected right after start-up.

An earlier run of experiments 0 to 4, on 2026-12-13 in Claude's cloud environment (Docker
29.10.1, with a stand-in image based on `nicolaka/netshoot` because that environment could
not download Debian packages), gave the same results apart from port numbers. Those reports
are in the git history of this folder.
