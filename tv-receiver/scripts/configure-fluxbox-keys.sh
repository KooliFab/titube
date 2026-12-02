#!/usr/bin/env bash
# Optional helper: bind media remote / mini-keyboard hotkeys in Fluxbox.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LAUNCHER="$SCRIPT_DIR/launch-home.sh"
KEYS_FILE="$HOME/.fluxbox/keys"
MARKER_START="# --- TiTube TV START ---"
MARKER_END="# --- TiTube TV END ---"
LEGACY_START="# --- TiTube TV (Rii i4) START ---"
LEGACY_END="# --- TiTube TV (Rii i4) END ---"
PORT="${TITUBE_TV_PORT:-8765}"

mkdir -p "$(dirname "$KEYS_FILE")"
touch "$KEYS_FILE"

for pair in "$MARKER_START|$MARKER_END" "$LEGACY_START|$LEGACY_END"; do
  start_m="${pair%%|*}"
  end_m="${pair##*|}"
  if grep -qF "$start_m" "$KEYS_FILE"; then
    awk -v start="$start_m" -v end="$end_m" '
      $0 == start { skip=1; next }
      $0 == end { skip=0; next }
      !skip { print }
    ' "$KEYS_FILE" > "${KEYS_FILE}.tmp"
    mv "${KEYS_FILE}.tmp" "$KEYS_FILE"
  fi
done

cat >> "$KEYS_FILE" <<EOF

$MARKER_START
XF86HomePage :Exec $LAUNCHER
Mod4 Home :Exec $LAUNCHER
XF86AudioPlay :Exec curl -fsS -X POST http://127.0.0.1:${PORT}/toggle
XF86AudioStop :Exec curl -fsS -X POST http://127.0.0.1:${PORT}/stop
XF86AudioNext :Exec curl -fsS -X POST http://127.0.0.1:${PORT}/next
XF86AudioRaiseVolume :Exec curl -fsS -X POST -H "Content-Type: application/json" -d '{"delta":5}' http://127.0.0.1:${PORT}/volume/delta
XF86AudioLowerVolume :Exec curl -fsS -X POST -H "Content-Type: application/json" -d '{"delta":-5}' http://127.0.0.1:${PORT}/volume/delta
XF86AudioMute :Exec curl -fsS -X POST http://127.0.0.1:${PORT}/mute/toggle
$MARKER_END
EOF

DISPLAY="${DISPLAY:-:0}" XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" fluxbox-remote reconfigure 2>/dev/null || true
echo "TiTube TV Fluxbox keybindings configured in $KEYS_FILE"
