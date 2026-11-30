#!/bin/bash
# Starts Predict.fun copy trading and BTC up/down. Secrets stay in the environment.
set -euo pipefail

cd /app
CFG=/app/config.json

python3 - <<'PY' &
from http.server import BaseHTTPRequestHandler, HTTPServer

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"ok"
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args):
        return

HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
PY
HEALTH_PID=$!

jq --arg venue "${PM_VENUE:-predict_fun}" '.venue = $venue' "$CFG" >"$CFG.new"
mv "$CFG.new" "$CFG"

if [[ -n "${PM_PREDICT_NETWORK:-}" ]]; then
  case "$PM_PREDICT_NETWORK" in
    testnet|mainnet) ;;
    *) echo "PM_PREDICT_NETWORK must be testnet or mainnet" >&2; exit 1 ;;
  esac
  jq --arg network "$PM_PREDICT_NETWORK" '.predict_fun.network = $network' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

if [[ -n "${PM_WALLETS_TO_TRACK:-}" ]]; then
  jq --arg raw "$PM_WALLETS_TO_TRACK" '
    .predict_fun.wallets_to_track =
      ($raw | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)))
  ' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

if [[ -n "${PM_CATEGORIES_ALLOW:-}" ]]; then
  jq --arg raw "$PM_CATEGORIES_ALLOW" '
    .filters.categories_allow =
      ($raw | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)))
  ' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

as_bool() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes) echo true ;;
    0|false|no) echo false ;;
    *) echo "expected true or false, got: $1" >&2; exit 1 ;;
  esac
}

if [[ -n "${PM_ENABLE_TRADING:-}" ]]; then
  jq --argjson enabled "$(as_bool "$PM_ENABLE_TRADING")" '.bot.enable_trading = $enabled' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

if [[ -n "${PM_MOCK_TRADING:-}" ]]; then
  jq --argjson mock "$(as_bool "$PM_MOCK_TRADING")" '.bot.mock_trading = $mock' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

# Live mode exits immediately without a key, which makes Coolify roll the deploy back.
if [[ "$(jq -r '.bot.enable_trading and (.bot.mock_trading | not)' "$CFG")" == "true" && -z "${PM_PRIVATE_KEY:-}" ]]; then
  echo "PM_PRIVATE_KEY is empty, so live trading is turned back off. Set the key, then redeploy."
  jq '.bot.enable_trading = false | .bot.mock_trading = true' "$CFG" >"$CFG.new"
  mv "$CFG.new" "$CFG"
fi

echo "venue=$(jq -r .venue "$CFG") network=$(jq -r .predict_fun.network "$CFG") enable_trading=$(jq -r .bot.enable_trading "$CFG") mock_trading=$(jq -r .bot.mock_trading "$CFG") wallets=$(jq -r '.predict_fun.wallets_to_track | length' "$CFG")"

pids=()
cleanup() {
  kill "$HEALTH_PID" "${pids[@]}" 2>/dev/null || true
  wait || true
}
trap cleanup TERM INT

start_bot() {
  local name="$1"
  if [[ "$name" == "copy-trading" ]]; then
    local count
    count="$(jq -r '.predict_fun.wallets_to_track | length' "$CFG")"
    if [[ "$count" == "0" ]]; then
      echo "[copy-trading] not started: set PM_WALLETS_TO_TRACK to the wallet you want to copy"
      return 0
    fi
  fi
  (
    stdbuf -oL -eL polymarket-toolkits --config "$CFG" --venue predict-fun run "$name" 2>&1 \
      | sed -u "s/^/[$name] /"
  ) &
  pids+=("$!")
  echo "[$name] started"
}

IFS=',' read -r -a bots <<<"${PM_BOTS:-copy-trading,btc-arb}"
for bot in "${bots[@]}"; do
  bot="$(printf '%s' "$bot" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [[ -n "$bot" ]] || continue
  start_bot "$bot"
done

if [[ "${#pids[@]}" -eq 0 ]]; then
  echo "no bots started" >&2
  cleanup
  exit 1
fi

set +e
wait -n
status=$?
set -e
cleanup
exit "$status"
