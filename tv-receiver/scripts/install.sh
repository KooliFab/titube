#!/usr/bin/env bash
# Generic Linux installer for TiTube TV (Raspberry Pi OS, Debian, Ubuntu, MX Linux).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RECEIVER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET_USER="${SUDO_USER:-$(id -un)}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [ -z "$TARGET_HOME" ]; then
  echo "ERROR: could not resolve home directory for user '$TARGET_USER'." >&2
  exit 1
fi

INSTALL_DIR="${TITUBE_TV_INSTALL_DIR:-$TARGET_HOME/titube-tv}"
CONFIG_DIR="$TARGET_HOME/.config/titube-tv"
LAN_SUBNET="${LAN_SUBNET:-192.168.0.0/16}"

echo "==> Installing system dependencies (mpv, ffmpeg, GTK3, Avahi, HDMI-CEC tools)..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  mpv ffmpeg curl v4l-utils alsa-utils avahi-daemon \
  python3 python3-gi python3-gi-cairo gir1.2-gtk-3.0

echo "==> Installing TiTube TV files into $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
cp -R "$RECEIVER_DIR/titube_tv" "$RECEIVER_DIR/config" "$RECEIVER_DIR/scripts" "$INSTALL_DIR/"
chmod +x "$INSTALL_DIR/scripts/"*.sh
chown -R "$TARGET_USER:$TARGET_USER" "$INSTALL_DIR"

echo "==> Preparing user configuration in $CONFIG_DIR..."
mkdir -p "$CONFIG_DIR"
if [ ! -f "$CONFIG_DIR/config.env" ]; then
  cp "$INSTALL_DIR/config/titube-tv.env.example" "$CONFIG_DIR/config.env"
fi
chown -R "$TARGET_USER:$TARGET_USER" "$CONFIG_DIR"

echo "==> Configuring HDMI-CEC permissions..."
cat > /etc/udev/rules.d/99-cec.rules <<'EOF'
KERNEL=="cec*", MODE="0660", GROUP="video"
EOF
usermod -aG video "$TARGET_USER" 2>/dev/null || true
udevadm control --reload-rules || true
# Load seco-cec only on boards that ship it (e.g. UDOO X86); Raspberry Pi exposes /dev/cec0 natively via vc4.
if modinfo seco-cec >/dev/null 2>&1; then
  grep -qxF "seco-cec" /etc/modules || echo "seco-cec" >> /etc/modules
  modprobe seco-cec || true
fi
udevadm trigger --subsystem-match=cec || true
if [ -e /dev/cec0 ]; then
  echo "    HDMI-CEC active (/dev/cec0)"
else
  echo "    Note: /dev/cec0 not detected (enable HDMI-CEC in firmware/BIOS if supported)."
fi

echo "==> Installing latest yt-dlp in $TARGET_HOME/.local/bin/yt-dlp..."
mkdir -p "$TARGET_HOME/.local/bin"
curl -fsSL https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o "$TARGET_HOME/.local/bin/yt-dlp"
chmod +x "$TARGET_HOME/.local/bin/yt-dlp"
chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.local"
runuser -u "$TARGET_USER" -- python3 "$INSTALL_DIR/titube_tv/prepare_ytdlp.py" \
  "$TARGET_HOME/.local/bin/yt-dlp" "$TARGET_HOME/.local/share/titube-tv/yt-dlp" || \
  echo "    Keeping standalone yt-dlp zipapp launcher."

echo "==> Enabling Bonjour/Avahi discovery (_titube._tcp:8765)..."
install -m 644 "$INSTALL_DIR/config/titube-tv.avahi.service" /etc/avahi/services/titube-tv.service
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  systemctl enable --now avahi-daemon || true
  systemctl restart avahi-daemon || true
else
  service avahi-daemon restart || true
fi

if command -v ufw >/dev/null 2>&1; then
  echo "==> Allowing LAN traffic to port 8765/tcp in ufw ($LAN_SUBNET)..."
  ufw allow from "$LAN_SUBNET" to any port 8765 proto tcp comment "TiTube TV (LAN)" || true
fi

echo "==> Configuring desktop autostart entries..."
AUTOSTART_DIR="$TARGET_HOME/.config/autostart"
mkdir -p "$AUTOSTART_DIR"
cat > "$AUTOSTART_DIR/titube-tv.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=TiTube TV Receiver
Comment=LAN media streaming receiver for TiTube (mpv + yt-dlp)
Exec=$INSTALL_DIR/scripts/start-receiver.sh
Terminal=false
X-GNOME-Autostart-enabled=true
EOF

cat > "$AUTOSTART_DIR/titube-tv-home.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=TiTube TV Home
Comment=Fullscreen 10-foot TV interface for TiTube
Exec=/bin/bash -c "sleep 3 && exec $INSTALL_DIR/scripts/launch-home.sh"
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
chown -R "$TARGET_USER:$TARGET_USER" "$AUTOSTART_DIR"

if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  echo "==> Installing systemd user unit (~/.config/systemd/user/titube-tv.service)..."
  UNIT_DIR="$TARGET_HOME/.config/systemd/user"
  mkdir -p "$UNIT_DIR"
  sed "s|%h/titube-tv|$INSTALL_DIR|g" "$INSTALL_DIR/config/titube-tv.service" > "$UNIT_DIR/titube-tv.service"
  chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.config/systemd"
fi

echo "==> Starting TiTube TV receiver..."
runuser -u "$TARGET_USER" -- env DISPLAY="${DISPLAY:-:0}" "$INSTALL_DIR/scripts/start-receiver.sh"

echo "==> Done! Verify at: http://$(hostname).local:8765/info"
