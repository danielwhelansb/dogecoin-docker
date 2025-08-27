#!/usr/bin/env bash
# dogecoin/docker-entrypoint.sh
# - Renders dogecoin.conf from a template or creates one with env defaults
# - Appends chain flags for regtest/testnet
# - Executes dogecoind with sensible default args (override via CMD args)

set -euo pipefail

log() { echo "[entrypoint] $*" >&2; }

# Defaults (can be overridden via environment)
: "${RPC_USER:=test}"
: "${RPC_PASSWORD:=test}"
: "${RPC_PORT:=22555}"
: "${P2P_PORT:=22556}"
: "${ZMQ_PORT:=28000}"
: "${DATADIR:=/var/lib/dogecoin}"
: "${CONF:=/var/lib/dogecoin/dogecoin.conf}"
: "${CHAIN:=mainnet}"

# Ensure directories exist
mkdir -p "$DATADIR"
mkdir -p "$(dirname "$CONF")"

# Export variables for envsubst/template rendering
export RPC_USER RPC_PASSWORD RPC_PORT P2P_PORT ZMQ_PORT DATADIR CONF CHAIN

TEMPLATE_PATH="/usr/local/share/dogecoin.conf.template"

# Render or create config
if [ -f "$TEMPLATE_PATH" ]; then
  log "Rendering config from template: $TEMPLATE_PATH -> $CONF"
  # envsubst comes from gettext-base
  envsubst < "$TEMPLATE_PATH" > "$CONF"
else
  if [ ! -f "$CONF" ]; then
    log "No template found and no existing config at $CONF. Creating with defaults."
    cat > "$CONF" <<EOF
server=1
txindex=1
rpcbind=0.0.0.0
rpcallowip=0.0.0.0/0
rpcuser=${RPC_USER}
rpcpassword=${RPC_PASSWORD}
rpcport=${RPC_PORT}
port=${P2P_PORT}
EOF
  else
    log "Using existing config at $CONF"
  fi
fi

# Append CHAIN-specific flags to config (idempotent)
case "$CHAIN" in
  regtest)
    if ! grep -qE '^\s*regtest\s*=\s*1\s*$' "$CONF"; then
      echo "regtest=1" >> "$CONF"
      log "Appended regtest=1 to $CONF"
    fi
    ;;
  testnet)
    if ! grep -qE '^\s*testnet\s*=\s*1\s*$' "$CONF"; then
      echo "testnet=1" >> "$CONF"
      log "Appended testnet=1 to $CONF"
    fi
    ;;
  mainnet|*)
    # No extra flags
    ;;
esac

# Default daemon args (can be extended/overridden by passing args to the container)
DEFAULT_ARGS=(
  -printtoconsole
  -reindex-chainstate
  -daemon=0
  -splash=0
  "-port=$P2P_PORT"
  "-rpcport=$RPC_PORT"
  "-zmqpubhashtx=tcp://0.0.0.0:$ZMQ_PORT"
  "-zmqpubhashblock=tcp://0.0.0.0:$ZMQ_PORT"
  "-zmqpubrawtx=tcp://0.0.0.0:$ZMQ_PORT"
  "-zmqpubrawblock=tcp://0.0.0.0:$ZMQ_PORT"
  "-datadir=$DATADIR"
  "-conf=$CONF"
)

# If no args provided, default to dogecoind with default args
if [ $# -eq 0 ]; then
  set -- dogecoind
fi

# If user passed only flags, run dogecoind with defaults plus those flags
if [[ "${1:-}" == -* ]]; then
  exec dogecoind "${DEFAULT_ARGS[@]}" "$@"
fi

# If command is dogecoind, run with defaults plus any extra args
if [ "$1" = "dogecoind" ]; then
  shift
  exec dogecoind "${DEFAULT_ARGS[@]}" "$@"
fi

# Otherwise, execute the provided command (e.g., bash)
exec "$@"
