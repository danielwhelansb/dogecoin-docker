# syntax=docker/dockerfile:1

# NOTE:
# Build with the build context set to the "dogecoin" directory so the local nix/ path is available:
#   docker build -t dogecoin -f dogecoin/Dockerfile dogecoin
#
# This Dockerfile:
# - Builds the local Nix derivation at nix/dogecoin.nix (wrapper around Dogecoin Core)
# - Copies the resulting binary wrapper and its full runtime closure into the final image
# - Exposes P2P 22556 and RPC 22555
# - Provides a mountable volume at /var/lib/dogecoin
# - Ensures the wrapper works by installing bash

#############################
# Stage 1: Build with Nix
#############################
FROM nixos/nix:2.18.1 AS builder

# Pin nixpkgs for reproducible builds (adjust as needed)
ARG NIXPKGS_URL=https://github.com/NixOS/nixpkgs/archive/nixos-24.05.tar.gz

# Bring in the local Nix expression
# Expectation: build context is the dogecoin/ directory, so ./nix exists
COPY nix /src/nix

# Build the package defined by local nix/dogecoin.nix
# dogecoin.nix returns a wrapper "dogecoind" script that execs the actual dogecoind from the Nix store.
RUN set -eux; \
    nix --version; \
    nix-build -E "let \
    pkgs = import (builtins.fetchTarball \"${NIXPKGS_URL}\") {}; \
    in pkgs.callPackage /src/nix/dogecoin.nix {}"; \
    out=$(readlink -f result); \
    echo "Built derivation at: $out"; \
    mkdir -p /closure-root/nix/store /out/bin; \
    # Copy the wrapper to a stable path for the next stage
    cp -f "$out/bin/dogecoind" /out/bin/dogecoind; \
    # Copy the full runtime closure for the wrapper (includes referenced store paths)
    for p in $(nix-store -qR "$out"); do \
    echo \"Copying $p\"; \
    cp -a "$p" /closure-root/nix/store/; \
    done; \
    echo \"Closure size:\"; du -sh /closure-root/nix/store || true; \
    ls -l /out/bin

#############################
# Stage 2: Runtime
#############################
FROM debian:bookworm-slim

# Create an unprivileged user and persistent data directory
ENV DOGECOIN_DATA=/var/lib/dogecoin \
    DATADIR=/var/lib/dogecoin \
    CHAIN=mainnet \
    RPC_PORT=22555 \
    P2P_PORT=22556 \
    ZMQ_PORT=28000 \
    CONF=/var/lib/dogecoin/dogecoin.conf

RUN set -eux; \
    apt-get update; \
    # bash is required for the wrapper's shebang (#!/usr/bin/env bash)
    apt-get install -y --no-install-recommends bash ca-certificates gettext-base; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --system doge; \
    useradd --system --no-create-home --gid doge --home-dir "${DOGECOIN_DATA}" doge; \
    mkdir -p "${DOGECOIN_DATA}"; \
    chown -R doge:doge "${DOGECOIN_DATA}"

# Copy the /nix/store closure so the wrapper and underlying binary can run without Nix
COPY --from=builder /closure-root/nix /nix

# Copy the wrapper onto PATH
COPY --from=builder /out/bin/dogecoind /usr/local/bin/dogecoind

# Copy dogecoin.conf template and set ownership
COPY dogecoin.conf /usr/local/share/dogecoin.conf.template
RUN chown doge:doge /usr/local/share/dogecoin.conf.template
# Copy entrypoint script and make it executable
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# Expose Dogecoin mainnet ports:
# - 22556: P2P
# - 22555: JSON-RPC
EXPOSE 22556 22555

# Declare a mount point for persistent chainstate, blocks, logs, etc.
VOLUME ["/var/lib/dogecoin"]

WORKDIR /var/lib/dogecoin
USER doge

# Stop the container cleanly on SIGTERM
STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["dogecoind"]
