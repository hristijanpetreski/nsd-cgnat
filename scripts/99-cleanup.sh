#!/usr/bin/env bash
# Remove everything the lab created and check that nothing is left.
#   bash scripts/99-cleanup.sh               containers, networks, volumes, lab images
#   bash scripts/99-cleanup.sh --keep-base   ...but keep the base images (debian, coredns)
#   bash scripts/99-cleanup.sh --all         ...and also clear Docker's build cache
#                                            (careful: that cache is shared with other projects)
LAB_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LAB_DIR"
export COMPOSE_PROJECT_NAME=cgnat-lab
KEEP_BASE=0; ALL=0
for a in "$@"; do
  case "$a" in --keep-base) KEEP_BASE=1 ;; --all) ALL=1 ;; *) echo "unknown option $a"; exit 1 ;; esac
done

echo "== 1. Stop and remove containers, networks and volumes (all profiles)"
docker compose --profile nat64 down --volumes --remove-orphans --timeout 2

echo "== 2. Remove the lab image"
docker image rm cgnat-lab:1 2>/dev/null || echo "   cgnat-lab:1 already gone"

if [ $KEEP_BASE -eq 0 ]; then
  echo "== 3. Remove the images the lab pulled"
  for img in coredns/coredns:1.11.3 debian:bookworm-slim; do
    docker image rm "$img" 2>/dev/null && echo "   removed $img" || echo "   $img not present or still used by something else"
  done
fi

if [ $ALL -eq 1 ]; then
  echo "== 4. Clear the build cache"
  docker builder prune --all --force
fi

echo
echo "== Verification"
fail=0
check() { # description, command that must print nothing
  local o; o=$(eval "$2")
  if [ -z "$o" ]; then echo "   OK   $1"; else echo "   LEFT $1:"; echo "$o" | sed 's/^/        /'; fail=1; fi
}
check "containers"  "docker ps -a --filter label=com.docker.compose.project=cgnat-lab --format '{{.Names}}'"
check "networks"    "docker network ls --filter label=com.docker.compose.project=cgnat-lab --format '{{.Name}}'"
check "volumes"     "docker volume ls --filter label=com.docker.compose.project=cgnat-lab --format '{{.Name}}'"
check "lab images"  "docker images --filter label=lab=cgnat-lab --format '{{.Repository}}:{{.Tag}}'"
[ $KEEP_BASE -eq 0 ] && check "base images" "docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(coredns/coredns:1.11.3|debian:bookworm-slim)$' || true"
command -v ip >/dev/null && check "host bridges for the lab subnets" "ip -4 addr 2>/dev/null | grep -E '192\.168\.[123]\.1/24|100\.64\.0\.1/24|198\.51\.100\.1/24' || true"
echo
if [ $fail -eq 0 ]; then echo "Clean: nothing from the lab is left in Docker."; else echo "Something is left, see above."; exit 1; fi
