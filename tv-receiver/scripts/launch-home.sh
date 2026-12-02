#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PID_FILE="$HOME/.local/state/titube-tv-home.pid"
CONFIG_FILE="${TITUBE_TV_CONFIG:-$HOME/.config/titube-tv/config.env}"

if [ -f "$CONFIG_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
  set +a
fi

export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
export PYTHONPATH="$APP_DIR${PYTHONPATH:+:$PYTHONPATH}"

# Toggle an existing GTK window between browsing and fullscreen playback.
if [ -f "$PID_FILE" ]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ "$OLD_PID" =~ ^[1-9][0-9]*$ ]] \
    && grep -zFq "titube_tv.home_ui" "/proc/$OLD_PID/cmdline" 2>/dev/null \
    && kill -USR1 "$OLD_PID" 2>/dev/null; then
    exit 0
  fi
fi

# Wake the TV via Wake-on-LAN / HDMI-CEC in the background.
PORT="${TITUBE_TV_PORT:-8765}"
curl -fsS --max-time 2 -X POST "http://127.0.0.1:${PORT}/tv/on" >/dev/null 2>&1 &

exec python3 -m titube_tv.home_ui
