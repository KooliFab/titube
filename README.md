# TiTube

A native multiplatform media player for **iOS, iPadOS, and macOS** paired with a lightweight **Linux / Raspberry Pi LAN TV streaming receiver**.

Built with Swift 6, SwiftUI, AVPlayer, and a modular 7-package architecture on Apple platforms, and a zero-dependency Python 3 + `mpv` + GTK3 receiver on Linux.

---

## Highlights

- **Native Apple Media Player (iOS 17+ / iPadOS 17+ / macOS 14+)**
  - Fluid two-state video player (fullscreen & draggable mini-player) powered by `AVPlayer` with Picture-in-Picture, background audio, and system Now Playing controls.
  - Dedicated **Music mode** with audio-focused queue, lyrics/related drawer, sleep timer, and repeat modes.
  - **Offline library** for saving video or audio-only streams locally with resume tracking.
  - **Local subscriptions & Watch Later** stored privately on-device with SwiftData, Google Takeout CSV import (English & French headers), and optional Google OAuth sync.
  - Optional **SponsorBlock** segment skipping with one-tap undo.
  - **Multilingual ready**: English by default with built-in French localization (`App/Resources/Localizable.xcstrings`).
- **LAN TV Streaming Receiver (`tv-receiver/`)**
  - Runs on **Raspberry Pi 4/5**, Intel mini-PCs, or any Debian/Ubuntu-based Linux machine over HDMI.
  - Automatic LAN discovery via **Bonjour / Avahi** (`_titube._tcp` on port `8765`) or manual IP/hostname entry.
  - Fullscreen 10-foot GTK3 TV interface + built-in responsive web remote.
  - Remote queue management, **HDMI-CEC** wake/standby, optional **Wake-on-LAN**, and automatic HDMI audio routing.

---

## Project Structure

```text
titube/
├── App/
│   ├── Config/             # Base.xcconfig & Local.xcconfig.example (signing/OAuth)
│   ├── Resources/          # Info.plist, Assets, macOS entitlements, Localizable.xcstrings
│   └── Sources/            # App entry point, navigation shells, App Intents, commands
├── Packages/
│   ├── Core/               # Domain models, contracts, and protocols
│   ├── DesignSystem/       # Theme, adaptive layout, shared media cards & controls
│   ├── YTData/             # Media catalog & feed parsing
│   ├── Storage/            # SwiftData persistence & Takeout CSV importer
│   ├── Playback/           # AVPlayer controller, web fallback, offline cache, LAN TV client
│   ├── PlayerUI/           # Fullscreen/mini video player, music player, TV remote session UI
│   └── Features/           # Home, Search, Music, Channel, Library, and Settings screens
├── Tests/                  # App UI tests and link parser tests
├── TiTube.xcodeproj/       # Multiplatform Xcode project (iOS, iPadOS, macOS)
├── tv-receiver/            # Generic Linux / Raspberry Pi TV streaming receiver
└── docs/                   # Architecture & receiver setup guides
```

See [docs/architecture.md](docs/architecture.md) for module responsibilities and data flow.

---

## Getting Started (Apple App)

### Requirements

- Xcode 16+ (Swift 6)
- iOS 17+ / iPadOS 17+ device or Simulator, or macOS 14+

### Local Configuration

Copy the configuration template to set your signing team, bundle identifier, and optional Google OAuth client key:

```bash
cp App/Config/Local.xcconfig.example App/Config/Local.xcconfig
```

`App/Config/Local.xcconfig` is gitignored so your signing team and OAuth keys stay local.

### Build & Run on Simulator or Mac

Open `TiTube.xcodeproj` in Xcode and select an iOS Simulator, Mac, or connected device — or build from the terminal:

```bash
xcodebuild -project TiTube.xcodeproj \
  -scheme TiTube \
  -destination "generic/platform=iOS Simulator" \
  CODE_SIGNING_ALLOWED=NO \
  build-for-testing
```

### Install on a Physical iPhone

1. Find your device UDID and signing Team ID:
   ```bash
   xcrun devicectl list devices
   security find-identity -v -p codesigning
   ```
2. Build, install, and launch:
   ```bash
   DEVICE_ID="<YOUR_UDID>"
   TEAM_ID="<YOUR_TEAM_ID>"
   BUNDLE_ID="org.titube.app" # or your custom PRODUCT_BUNDLE_IDENTIFIER from Local.xcconfig

   xcodebuild -project TiTube.xcodeproj \
     -scheme TiTube \
     -configuration Debug \
     -destination "id=$DEVICE_ID" \
     -derivedDataPath DerivedData \
     DEVELOPMENT_TEAM="$TEAM_ID" \
     -allowProvisioningUpdates \
     build && \
   xcrun devicectl device install app \
     --device "$DEVICE_ID" \
     DerivedData/Build/Products/Debug-iphoneos/TiTube.app && \
   xcrun devicectl device process launch \
     --device "$DEVICE_ID" \
     "$BUNDLE_ID"
   ```

---

## Getting Started (TV Receiver — Linux / Raspberry Pi)

On your Raspberry Pi or Linux TV box:

```bash
cd tv-receiver
sudo ./scripts/install.sh
```

Configure optional hardware decoding, Wake-on-LAN, language (`en`/`fr`), or an API token in `~/.config/titube-tv/config.env`.

Full setup instructions (including Raspberry Pi OS Wayland vs. X11, HDMI-CEC, and UDOO/Intel VA-API notes) are in [docs/tv-receiver.md](docs/tv-receiver.md) and [tv-receiver/README.md](tv-receiver/README.md).

---

## Running Tests

### Swift Package Unit Tests (Offline)

```bash
for pkg in Core Storage YTData PlayerUI Features Playback; do
  swift test --package-path "Packages/$pkg"
done
```

### TV Receiver Tests

```bash
python3 -m unittest discover -s tv-receiver/tests -v
```

---

## Localization

TiTube uses English (`en`) as its source language and ships with French (`fr`) translations:

- **Apple app**: Edit `App/Resources/Localizable.xcstrings` in Xcode to review French strings or add new languages.
- **TV receiver**: Edit `tv-receiver/titube_tv/i18n.py` and set `TITUBE_TV_LANG=<lang>` (e.g. `fr` or `en`).

---

## License

Released under the [MIT License](LICENSE).
