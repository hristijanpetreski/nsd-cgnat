#!/usr/bin/env bash
# Proves the lab cannot reach the real internet and does not use the host as a router.
source "$(dirname "$0")/lib.sh"
need_lab
out 00-isolation.md "Isolation check"
say "| container | default route | ping 1.1.1.1 (real internet) |"
say "|---|---|---|"
fail=0
for svc in $(docker compose ps --status running --services | sort); do
  [ "$svc" = dns64 ] && continue        # CoreDNS image has no shell; it only answers DNS
  def=$(x "$svc" sh -c 'ip route show default; ip -6 route show default' 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')
  if x "$svc" ping -c1 -W1 1.1.1.1 >/dev/null 2>&1; then p="REACHABLE (bad)"; fail=1; else p="unreachable (good)"; fi
  # a default route through the host bridge would be "via x.x.x.1" or "via fd00:64::1"
  if echo "$def" | grep -Eq 'via ([0-9]+\.){3}1( |$)|via fd00:64::1( |$)'; then fail=1; def="$def (via host bridge, bad)"; fi
  say "| $svc | ${def:-none} | $p |"
done
[ $fail -eq 0 ] && say "\nResult: PASS, no lab container can leave the lab." || say "\nResult: FAIL, see the table."
echo "Saved to $OUT"
