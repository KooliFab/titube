# TV Receiver Setup Guide (Raspberry Pi & Linux)

This guide explains how to set up **TiTube TV** on a Raspberry Pi, Intel mini-PC, UDOO X86, or any Linux desktop connected to a TV over HDMI.

## Supported Hardware

| Device | Recommended Decoding | HDMI-CEC | Notes |
| --- | --- | --- | --- |
| **Raspberry Pi 4 / 5** (Raspberry Pi OS 64-bit) | `TITUBE_TV_HWDEC=auto-safe` | Built-in (`/dev/cec0`) | Works on Wayland (fullscreen `mpv`) or X11 (embedded preview inside GTK3 via `raspi-config`) |
| **Intel Mini-PC / NUC / UDOO X86** | `TITUBE_TV_HWDEC=vaapi` (+ `LIBVA_DRIVER_NAME=i965` on CherryView/Braswell) | `seco-cec` (auto-loaded if available) or USB-CEC | Full embedded playback under X11 (XFCE, LXDE, Fluxbox, etc.) |
| **Debian / Ubuntu Desktop** | `TITUBE_TV_HWDEC=auto-safe` | Supported if `/dev/cec*` is present | Supports both desktop autostart and `systemd --user` |

## Setup Steps

1. Clone the repository on your Linux device (or copy the `tv-receiver/` folder):
   ```bash
   git clone https://github.com/KooliFab/titube.git
   cd titube/tv-receiver
   ```
2. Run the installer:
   ```bash
   sudo ./scripts/install.sh
   ```
3. Optional — customize `~/.config/titube-tv/config.env`:
   - Set `TITUBE_TV_LANG=fr` for French (English is the default).
   - Add `TITUBE_TV_WOL_MAC` and `TITUBE_TV_WOL_BROADCAST` to wake a networked TV via Wake-on-LAN.
   - Set `TITUBE_TV_HWDEC=vaapi` and `LIBVA_DRIVER_NAME=i965` on older Intel boards (such as UDOO X86).
   - Set `TITUBE_TV_TOKEN` if you want to require an auth token on API requests.
     Enter the same token in TiTube under Settings → TiTube TV → Access token; the web remote asks for it once per browser session.
   - Set `TITUBE_TV_ALLOWED_HOSTS` (comma-separated) if you reach the receiver through a name other than an IP address, `localhost`, its hostname or a `*.local` name (for example a VPN DNS name); requests addressed to any other name are refused.
   - `TITUBE_TV_MAX_FPS` (default `30`): videos above this frame rate play at half rate (60 → 30 fps, 50 → 25 fps) at full resolution, which keeps playback smooth on low-power boards. Set `0` on hardware that handles 60 fps.
4. Check that the receiver is up:
   ```bash
   curl http://$(hostname).local:8765/info
   ```
5. Open **TiTube** on your iPhone, iPad, or Mac — the TV receiver will appear automatically under **Settings → TiTube TV** and in the player’s TV menu.

## Optional: Run with systemd

On systemd-based systems (Raspberry Pi OS, Debian, Ubuntu), `install.sh` also installs `~/.config/systemd/user/titube-tv.service`:

```bash
systemctl --user daemon-reload
systemctl --user enable --now titube-tv.service
journalctl --user -u titube-tv.service -f
```

## Optional: Mini-Keyboard / Remote Hotkeys (Fluxbox)

If your TV box uses Fluxbox with a wireless mini-keyboard or remote (such as a Rii i4), bind the Home and media keys automatically:

```bash
~/titube-tv/scripts/configure-fluxbox-keys.sh
```
