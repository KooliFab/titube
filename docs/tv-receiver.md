# TV Receiver Setup Guide (Linux & Raspberry Pi)

TiTube TV turns any HDMI-capable Linux board — such as a **Raspberry Pi 4 / 5**, Intel NUC, mini-PC, or **UDOO X86** — into a remote-controlled LAN media streaming receiver for the TiTube Apple app.

## Supported Platforms

| Platform | Video Hardware Decoding | HDMI-CEC | Notes |
| --- | --- | --- | --- |
| **Raspberry Pi 4 / 5** (Raspberry Pi OS 64-bit) | `TITUBE_TV_HWDEC=auto-safe` | Native (`/dev/cec0` via `vc4`) | Switch to X11 in `raspi-config` for embedded GTK preview, or keep Wayland for fullscreen `mpv` |
| **Intel Mini-PC / NUC / UDOO X86** | `TITUBE_TV_HWDEC=vaapi` (+ `LIBVA_DRIVER_NAME=i965` on CherryView/Braswell) | `seco-cec` (auto-detected if present) or USB-CEC | Works seamlessly under X11 (XFCE, LXDE, Fluxbox, etc.) |
| **Generic Debian / Ubuntu Desktop** | `TITUBE_TV_HWDEC=auto-safe` | If hardware exposes `/dev/cec*` | Includes both desktop autostart and `systemd --user` unit |

## Step-by-Step Installation

1. Copy the `tv-receiver/` folder to your Linux device (or clone the repository):
   ```bash
   git clone https://github.com/KooliFab/titube.git
   cd titube/tv-receiver
   ```
2. Run the installer:
   ```bash
   sudo ./scripts/install.sh
   ```
3. Customize `~/.config/titube-tv/config.env` if needed:
   - Set `TITUBE_TV_LANG=fr` for French UI (defaults to `en`).
   - Set `TITUBE_TV_WOL_MAC` and `TITUBE_TV_WOL_BROADCAST` if your TV supports Wake-on-LAN.
   - Set `TITUBE_TV_HWDEC=vaapi` and `LIBVA_DRIVER_NAME=i965` on older Intel boards (such as UDOO X86).
   - Optionally set `TITUBE_TV_TOKEN` to require a shared secret on API requests.
4. Verify the receiver is responding on your network:
   ```bash
   curl http://$(hostname).local:8765/info
   ```
5. Open TiTube on your iPhone, iPad, or Mac — the receiver appears automatically under **Settings → TiTube TV** and via the TV cast button in the player.

## Optional: Managing with systemd

On systemd-based distributions (Raspberry Pi OS, Debian, Ubuntu), `install.sh` installs a user unit at `~/.config/systemd/user/titube-tv.service`:

```bash
systemctl --user daemon-reload
systemctl --user enable --now titube-tv.service
journalctl --user -u titube-tv.service -f
```

## Optional: Fluxbox / Mini-Keyboard Media Keys

If you use Fluxbox with a wireless mini-keyboard/remote (e.g., Rii i4), bind the media and Home keys automatically:

```bash
~/titube-tv/scripts/configure-fluxbox-keys.sh
```
