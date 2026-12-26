#!/usr/bin/env bash
set -eo pipefail

PORT="${PORT:-8090}"
RESTART_INTERVAL="${RESTART_INTERVAL_SECONDS:-17400}"
PULSE_OWNER="${PULSE_OWNER:-notrequiredna}"
PULSE_REPO="${PULSE_REPO:-wa-pulse-relay}"
VERCEL_APP_URL="${VERCEL_APP_URL:-https://asllm.vercel.app}"

echo "============================================================"
echo " AS Cloud WA Pulse Relay (Encrypted Payload • 5h Cycle)"
echo " Repo: $PULSE_OWNER/$PULSE_REPO | Port: $PORT"
echo "============================================================"

SERVER_PID=""
TUNNEL_PID=""

if [ -z "${WA_PAYLOAD_KEY:-}" ]; then
    echo "ERROR: WA_PAYLOAD_KEY secret is missing in Settings -> Secrets and variables -> Actions."
    exit 1
fi

commit_state() {
    local tok="${WA_GH_PAT:-${GITHUB_TOKEN:-}}"
    if [ -z "$tok" ]; then
        echo "[warn] No WA_GH_PAT or GITHUB_TOKEN available to publish endpoint.txt"
        return 0
    fi
    git config user.name "github-actions[bot]"
    git config user.email "github-actions[bot]@users.noreply.github.com"
    git remote set-url origin "https://x-access-token:${tok}@github.com/${PULSE_OWNER}/${PULSE_REPO}.git"
    git fetch origin main --quiet || true
    git add -f endpoint.txt 2>/dev/null || true
    [ -f "payload/sessions.enc" ] && git add -f payload/sessions.enc || true
    if ! git diff --cached --quiet; then
        git commit -m "chore: sync encrypted state [skip ci]" || true
        git pull --rebase -X ours origin main >/dev/null 2>&1 || true
        git push origin main || echo "[warn] git push failed — check contents:write permission"
    fi
}

cleanup() {
    local rc=$?
    echo "[cycle] Graceful shutdown — flushing encrypted sessions..."
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill -TERM "$SERVER_PID" 2>/dev/null || true
        for _ in $(seq 1 20); do
            kill -0 "$SERVER_PID" 2>/dev/null || break
            sleep 0.5
        done
    fi
    [ -n "$TUNNEL_PID" ] && kill -TERM "$TUNNEL_PID" 2>/dev/null || true
    commit_state
    exit "$rc"
}
trap cleanup SIGINT SIGTERM EXIT

start_node() {
    node boot.mjs &
    SERVER_PID=$!
    for _ in $(seq 1 45); do
        if ! kill -0 "$SERVER_PID" 2>/dev/null; then
            echo "ERROR: boot.mjs exited immediately — verify WA_PAYLOAD_KEY matches payload/runtime.enc."
            exit 1
        fi
        if curl -sf "http://127.0.0.1:$PORT/health" | grep -q '"ok":true'; then
            echo "[cycle] Encrypted relay healthy (PID $SERVER_PID)"
            return 0
        fi
        sleep 1
    done
    echo "[warn] Local health check timed out"
}

publish_url() {
    local pub="$1"
    echo "[tunnel] Live endpoint published."
    echo "$pub" > endpoint.txt
    if [ -n "${WA_RELAY_SECRET:-}" ]; then
        SIG=$(node -e "import('node:crypto').then(c=>console.log(c.createHmac('sha256',process.env.WA_RELAY_SECRET).update(process.argv[1]).digest('hex')))" "$pub")
        curl -sf -X POST -H "Content-Type: application/json" \
          -d "{\"url\":\"$pub\",\"sig\":\"$SIG\"}" \
          "$VERCEL_APP_URL/api/health?action=wa_pulse_set_url" >/dev/null || true
    fi
    commit_state
}

start_tunnel() {
    command -v cloudflared >/dev/null 2>&1 || return 1
    for attempt in 1 2 3 4 5 6; do
        [ -n "$TUNNEL_PID" ] && kill -TERM "$TUNNEL_PID" 2>/dev/null || true
        rm -f tunnel.log
        cloudflared tunnel --url "http://127.0.0.1:$PORT" --no-autoupdate > tunnel.log 2>&1 &
        TUNNEL_PID=$!
        for _ in $(seq 1 45); do
            sleep 1
            kill -0 "$TUNNEL_PID" 2>/dev/null || break
            URL=$(grep -oE "https://[-a-zA-Z0-9]+\.trycloudflare\.com" tunnel.log | grep -v "api.trycloudflare.com" | head -n 1 || true)
            if [ -n "$URL" ]; then
                publish_url "$URL"
                return 0
            fi
        done
        sleep 6
    done
    return 1
}

start_node
start_tunnel || true

ELAPSED=0
SYNC_EVERY=300
LAST_SYNC=0
while [ "$ELAPSED" -lt "$RESTART_INTERVAL" ]; do
    sleep 30
    ELAPSED=$((ELAPSED + 30))
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        echo "[cycle] Relay exited unexpectedly — restarting..."
        start_node
    fi
    if command -v cloudflared >/dev/null 2>&1 && { [ -z "$TUNNEL_PID" ] || ! kill -0 "$TUNNEL_PID" 2>/dev/null; }; then
        echo "[cycle] Tunnel dropped — reconnecting..."
        start_tunnel || true
    fi
    # Periodically push encrypted session checkpoint if changed (zero plaintext!)
    if [ $((ELAPSED - LAST_SYNC)) -ge "$SYNC_EVERY" ]; then
        LAST_SYNC=$ELAPSED
        commit_state
    fi
done

echo "[cycle] 4h50m window complete — handing off to next 5h cycle."
