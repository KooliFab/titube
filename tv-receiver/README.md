# TiTube TV (Raspberry Pi & Linux)

**TiTube TV** turns a **Raspberry Pi**, mini-PC, or any Linux computer plugged into a TV over HDMI into a living-room media player.

You can browse and play videos or music directly on the TV with a remote/mini-keyboard, or stream straight from the **TiTube** app on your iPhone, iPad, or Mac over your home Wi-Fi.

---

## What’s Included

- **Automatic Wi-Fi discovery**: Advertises itself via Bonjour/Avahi (`_titube._tcp` on port `8765`) so TiTube on iOS/iPadOS/macOS finds your TV automatically.
- **10-foot TV interface** (`titube_tv.home_ui`): Fullscreen dark interface built with GTK3 for couch navigation (watch history, video & music search, live playback preview, and queue).
- **Web remote**: Control playback or paste links from any browser on your local network at `http://<device>.local:8765/`.
- **Smooth hardware-accelerated playback**: Uses `mpv` and `yt-dlp` under the hood with zero extra Python (`pip`) packages to install.
- **TV automation**: Wakes your TV via HDMI-CEC or Wake-on-LAN and automatically switches audio to HDMI.
- **English & French UI**: Defaults to English; set `TITUBE_TV_LANG=fr` for French.

---

## Installation

Works on **Raspberry Pi OS**, **Debian**, **Ubuntu**, and **MX Linux**:

```bash
cd tv-receiver
sudo ./scripts/install.sh
```

The installer installs `mpv`, `ffmpeg`, `yt-dlp`, GTK3, Avahi, and `v4l-utils`, sets up autostart, and creates a local config file at `~/.config/titube-tv/config.env`.

---

## Configuration

Edit `~/.config/titube-tv/config.env` to match your hardware and preferences:

```bash
# Display language: en (default) or fr
TITUBE_TV_LANG=en

# Hardware video decoding:
# - Raspberry Pi 4/5 & most Linux systems: auto-safe (default)
# - Intel CherryView/Braswell / UDOO X86:
# TITUBE_TV_HWDEC=vaapi
# LIBVA_DRIVER_NAME=i965

# Videos above this frame rate play at half rate (60 -> 30 fps) at full
# resolution, which avoids dropped frames on low-power boards. 0 = no limit.
# TITUBE_TV_MAX_FPS=30

# Optional: wake a networked Smart TV via Wake-on-LAN
# TITUBE_TV_WOL_MAC=AA:BB:CC:DD:EE:FF
# TITUBE_TV_WOL_BROADCAST=192.168.1.255

# Optional: require a shared token for LAN API requests
# TITUBE_TV_TOKEN=your-random-secret

# Optional: extra host names the receiver answers to (comma-separated), e.g. a VPN DNS name.
# IP addresses, localhost, the machine's hostname and *.local names are always accepted.
# TITUBE_TV_ALLOWED_HOSTS=
```

Restart the receiver after editing `config.env`:

```bash
~/titube-tv/scripts/start-receiver.sh
```

---

## Raspberry Pi Notes

- **Wayland vs. X11**: Raspberry Pi OS Bookworm/Trixie uses Wayland by default, where `mpv` opens in its own fullscreen window automatically. If you want live video embedded inside the GTK3 TV interface, switch to **X11** via `sudo raspi-config` → *Advanced Options* → *Wayland* → *X11*.
- **HDMI-CEC**: Works out of the box on Raspberry Pi via `/dev/cec0`.
- **HDMI audio**: Works with both PipeWire/PulseAudio and direct ALSA `vc4-hdmi` output.

---

## Running Manually & Tests

```bash
# Start the background receiver server
PYTHONPATH=. python3 -m titube_tv.server

# Open the fullscreen TV interface
PYTHONPATH=. python3 -m titube_tv.home_ui

# Run tests
python3 -m unittest discover -s tests -v
```
