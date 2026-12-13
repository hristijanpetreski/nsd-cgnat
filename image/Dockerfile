# One image for every lab node (clients, CPEs, the CGN, servers, the NAT64 box).
# Debian is used because tayga (the NAT64 translator) is in Debian's main repository.
FROM debian:bookworm-slim

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      iproute2 iputils-ping traceroute nftables conntrack tcpdump \
      python3 curl dnsutils procps tayga \
 && rm -rf /var/lib/apt/lists/*

LABEL org.opencontainers.image.title="cgnat-lab node" \
      lab="cgnat-lab"
