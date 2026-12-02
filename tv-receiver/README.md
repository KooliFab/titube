# TiTube TV Receiver (Linux & Raspberry Pi)

A lightweight, zero-pip-dependency Python 3 LAN media streaming receiver powered by `mpv`, `yt-dlp`, GTK3, Avahi/Bonjour (`_titube._tcp`), HDMI-CEC, and Wake-on-LAN.

It runs on any Debian/Ubuntu-based Linux device connected to a TV via HDMI — including **Raspberry Pi 4 / 5**, Intel mini-PCs, and **UDOO X86**.

## Features

- **LAN discovery**: Announces `_titube._tcp` on port `8765` via Avahi so the TiTube iOS/iPadOS/macOS app finds it automatically.
- **10-foot GTK3 interface** (`titube_tv.home_ui`): Keyboard/remote-friendly home history, video & music search, live preview, and queue management.
- **Built-in web remote**: Open `http://<device>.local:8765/` from any browser on your local network.
- **Hardware decoding**: Defaults to `mpv --hwdec=auto-safe` (works out of the box on Raspberry Pi and modern Linux); configurable via `~/.config/titube-tv/config.env`.
- **HDMI-CEC & Wake-on-LAN**: Automatically wakes the TV and switches HDMI input on playback.
- **Multilingual UI**: English by default, French built-in (`TITUBE_TV_LANG=fr` or system `LANG`).

## Installation (Debian / Ubuntu / Raspberry Pi OS / MX Linux)

```bash
cd tv-receiver
sudo ./scripts/install.sh
```

Then edit `~/.config/titube-tv/config.env` to customize optional settings:

```bash
# Language: en (default) or fr
TITUBE_TV_LANG=en

# Hardware decoding (default: auto-safe)
# For Intel CherryView/Braswell/UDOO X86:
# TITUBE_TV_HWDEC=vaapi
# LIBVA_DRIVER_NAME=i965

# Optional Wake-on-LAN for networked TVs
# TITUBE_TV_WOL_MAC=AA:BB:CC:DD:EE:FF
# TITUBE_TV_WOL_BROADCAST=192.168.1.255

# Optional API token for LAN security
# TITUBE_TV_TOKEN=your-random-secret
```

### Raspberry Pi Notes

- **Embedded playback vs. Wayland**: Raspberry Pi OS Bookworm/Trixie defaults to Wayland (`labwc`/`wayfire`), where X11 window embedding (`--wid`) is not available. TiTube TV detects Wayland automatically and opens `mpv` in fullscreen mode. If you prefer embedded picture-in-picture playback inside the GTK3 interface, switch to **X11** via `sudo raspi-config` → *Advanced Options* → *Wayland* → *X11*.
- **HDMI-CEC**: Works natively on Raspberry Pi through `/dev/cec0` (`v4l-utils` / `cec-ctl`).
- **Audio**: Both PipeWire/PulseAudio and direct ALSA `vc4-hdmi` fallback are supported.

## Running Manually & Tests

```bash
# Start the HTTP receiver
PYTHONPATH=. python3 -m titube_tv.server

# Start the 10-foot GTK3 TV interface
PYTHONPATH=. python3 -m titube_tv.home_ui

# Run unit tests
python3 -m unittest discover -s tests -v
```
