#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STATE_DIR="$HOME/.local/state"
PID_FILE="$STATE_DIR/titube-tv.pid"
LOG_FILE="$STATE_DIR/titube-tv.log"
CONFIG_FILE="${TITUBE_TV_CONFIG:-$HOME/.config/titube-tv/config.env}"

mkdir -p "$STATE_DIR"

if [ -f "$CONFIG_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
  set +a
fi

if [ -f "$PID_FILE" ]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    kill "$OLD_PID" 2>/dev/null || true
    sleep 0.5
  fi
fi

export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export PATH="$HOME/.local/bin:$PATH"
export PYTHONPATH="$APP_DIR${PYTHONPATH:+:$PYTHONPATH}"
export TITUBE_TV_PORT="${TITUBE_TV_PORT:-8765}"

nohup python3 -m titube_tv.server >> "$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"
echo "TiTube TV started (PID $(cat "$PID_FILE")) on port $TITUBE_TV_PORT"
