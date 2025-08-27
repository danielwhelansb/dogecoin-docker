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
    P2P_PORT=22556

RUN set -eux; \
    apt-get update; \
    # bash is required for the wrapper's shebang (#!/usr/bin/env bash)
    apt-get install -y --no-install-recommends bash ca-certificates; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --system doge; \
    useradd --system --no-create-home --gid doge --home-dir "${DOGECOIN_DATA}" doge; \
    mkdir -p "${DOGECOIN_DATA}"; \
    chown -R doge:doge "${DOGECOIN_DATA}"

# Copy the /nix/store closure so the wrapper and underlying binary can run without Nix
COPY --from=builder /closure-root/nix /nix

# Copy the wrapper onto PATH
COPY --from=builder /out/bin/dogecoind /usr/local/bin/dogecoind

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

# By default, run the daemon. Pass arguments at `docker run` time if needed.
# Example:
#   docker run -v doge-data:/var/lib/dogecoin -p 22556:22556 -p 22555:22555 IMAGE \
#     dogecoind -printtoconsole -datadir=/var/lib/dogecoin
ENTRYPOINT ["dogecoind"]
CMD []
