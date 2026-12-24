# TiTube

**TiTube** is a native media player for **iPhone, iPad, Mac, and Android**, paired with an optional **TV app for Raspberry Pi and Linux**.

Browse videos, listen to music in the background, build offline playlists on your mobile or desktop devices, and stream anything straight to your living-room TV over your home Wi-Fi.

---

## What It Does

TiTube has three parts that work independently or together over your local network:

### 1. TiTube for Apple Devices (iOS 17+, iPadOS 17+, macOS 14+)
- **Smooth video player**: Fullscreen and draggable mini-player built on Apple’s native `AVPlayer`, with Picture-in-Picture, playback speed controls, subtitles, and background audio.
- **Dedicated Music mode**: Switch between audio and video on the fly, view lyrics and related tracks, set a sleep timer, and build local playlists.
- **Offline playback**: Save videos or audio-only `.m4a` tracks on your device to watch or listen without an internet connection.
- **Private on-device library**: Subscriptions, Watch Later, watch history, and resume positions are stored locally using SwiftData. Import subscriptions from Google Takeout CSV or optionally sync with your Google account.
- **Optional SponsorBlock support**: Automatically skip sponsored segments, intros, or outros, with one-tap undo.
- **Multilingual**: English by default with built-in French localization.

### 2. TiTube for Android (Android 8.0+ / API 26+, Kotlin & Jetpack Compose)
- **Native Media3 player (`ExoPlayer` + `MediaLibraryService`)**: Smooth fullscreen, mini-player, Picture-in-Picture, background audio, lockscreen/headset controls, quick `OG`/`FR` audio track switching, subtitles, video tabs with on-disk `SimpleCache`, and WebView fallback.
- **Dedicated Music mode**: Song/Video toggle, lyrics, auto-radio queue, sleep timer, liked songs, and local playlists.
- **Android Auto**: Browse your music library, downloads, and suggestions on the car's screen, search, or ask by voice, with like, shuffle, and repeat buttons.
- **Offline downloads (`WorkManager`)**: Background video & audio-only `.m4a` downloads with optional Wi-Fi-only liked-music sync.
- **Private on-device library**: Room (SQLite) + Jetpack DataStore, Google Takeout CSV import, and optional Google OAuth sync via AppAuth.
- **LAN TiTube TV control**: Automatic `_titube._tcp` discovery via `NsdManager`, manual address + optional token auth, live queue, seek, volume, and HDMI-CEC power controls.
- **Multilingual**: English by default with built-in French localization (`strings.xml`).

### 3. TiTube TV for Raspberry Pi & Linux (`tv-receiver/`)
- **Turn any HDMI Linux board into a TV player**: Runs on Raspberry Pi 4/5, mini-PCs, or Linux desktops plugged into a TV.
- **Stream from your phone or Mac**: Automatically discovered on your local Wi-Fi via Bonjour/Avahi — tap the TV button in TiTube to play on your TV, manage the queue, seek, or adjust volume remotely.
- **10-foot TV interface**: Fullscreen GTK3 interface designed for a TV remote or mini-keyboard, with watch history, video/music search, live preview, and queue controls.
- **Browser remote**: Control playback from any phone or laptop on your Wi-Fi at `http://<device>.local:8765/`.
- **TV power & audio automation**: Wakes your TV over HDMI-CEC or Wake-on-LAN and routes audio to HDMI automatically.

---

## Project Layout

```text
titube/
├── App/
│   ├── Config/             # Build settings & Local.xcconfig.example (signing / optional OAuth)
│   ├── Resources/          # Info.plist, Assets, macOS entitlements, Localizable.xcstrings (EN/FR)
│   └── Sources/            # App entry point, navigation shells, App Intents, keyboard shortcuts
├── Packages/
│   ├── Core/               # Shared models and protocols
│   ├── DesignSystem/       # Theme, adaptive layout, media cards, and shared controls
│   ├── YTData/             # Media catalog, search, and subscription feed parsers
│   ├── Storage/            # On-device SwiftData library and Google Takeout CSV import
│   ├── Playback/           # Native AVPlayer engine, web fallback, offline cache, TV client
│   ├── PlayerUI/           # Fullscreen/mini player, music player, and TV remote sheet
│   └── Features/           # Home, Search, Music, Channel, Library, and Settings screens
├── Tests/                  # UI tests and link parser tests
├── TiTube.xcodeproj/       # Xcode project for iOS, iPadOS, and macOS
├── android/                # Native Kotlin / Jetpack Compose / Media3 Android app
│   ├── app/                # Composition root, adaptive shell, WebView home, OAuth, intents
│   ├── core/               # Pure Kotlin domain models, contracts, VideoTabs, link parser
│   ├── designsystem/       # TiTubeTheme (Light/Graphite/OLED), cards, Coil 3 cache, EN/FR strings
│   ├── ytdata/             # InnerTube WEB & WEB_REMIX catalogs, Atom feeds, Data API v3
│   ├── storage/            # Room SQLite library, DataStore settings, Takeout CSV parser
│   ├── playback/           # Media3 ExoPlayer, MediaSessionService, WorkManager offline, RemoteTVClient
│   ├── playerui/           # Video HUD, mini-player, video tabs, comments, music player, TV remote
│   └── feature/            # Search, Channel, Library, Music, Subscriptions, and Settings screens
├── tv-receiver/            # Companion TV app for Raspberry Pi and Linux
└── docs/                   # Architecture notes & Linux/Raspberry Pi setup guide
```

See [docs/architecture.md](docs/architecture.md) for a deeper look at how the modules fit together.

---

## Quick Start — Apple App

### Requirements
- Xcode 16+ (Swift 6)
- iPhone/iPad running iOS 17+ (or iOS Simulator), or a Mac running macOS 14+

### 1. Configure Local Signing (for Physical Devices)
Copy the local configuration template to enter your Apple Development Team ID, bundle identifier, and optional Google OAuth key:

```bash
cp App/Config/Local.xcconfig.example App/Config/Local.xcconfig
```

`App/Config/Local.xcconfig` is gitignored so personal signing details never leave your machine.

### 2. Build & Run
Open `TiTube.xcodeproj` in Xcode and press **Run** on a Simulator, Mac, or connected iPhone/iPad.

To build from the terminal for the iOS Simulator:

```bash
xcodebuild -project TiTube.xcodeproj \
  -scheme TiTube \
  -destination "generic/platform=iOS Simulator" \
  CODE_SIGNING_ALLOWED=NO \
  build-for-testing
```

To build, install, and launch on a physical iPhone from the terminal:

```bash
# 1. List connected devices to find your UDID
xcrun devicectl list devices

# 2. Build, install, and launch (uses App/Config/Local.xcconfig)
DEVICE_ID="<YOUR_UDID>"
BUNDLE_ID="org.titube.app" # Match PRODUCT_BUNDLE_IDENTIFIER from Local.xcconfig

xcodebuild -project TiTube.xcodeproj \
  -scheme TiTube \
  -configuration Debug \
  -destination "id=$DEVICE_ID" \
  -derivedDataPath DerivedData \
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

## Quick Start — Android App

### Requirements
- JDK 17 or 21
- Android SDK (API 36 platform + build-tools)

### 1. Optional Local Configuration
Copy the local template to customize your `applicationId`, release keystore, or optional Google OAuth Android client ID:

```bash
cp android/local.properties.example android/local.properties
```

`android/local.properties` is gitignored so personal signing details never leave your machine.

### 2. Build & Run
```bash
cd android
./gradlew :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

### 3. Android Auto
Android Auto hides apps that do not come from an app store until you allow them:

1. In the Android Auto settings on your phone, tap **Version** repeatedly to turn on developer mode.
2. In the menu at the top right, open **Developer settings** and turn on **Unknown sources**.
3. Connect to the car. If TiTube is missing, look for it under **Customize launcher**.

To try it without a car, install the [Desktop Head Unit](https://developer.android.com/training/cars/testing/dhu) (`sdkmanager "extras;google;auto"`), choose **Start head unit server** in the same menu, then run:

```bash
adb forward tcp:5277 tcp:5277
"$ANDROID_HOME/extras/google/auto/desktop-head-unit"
```

Update Android Auto first: versions such as 13.4 carry a certificate that expired in May 2025, and stop with "Communication error 14".

---

## Quick Start — TV App (Raspberry Pi / Linux)

On your Raspberry Pi or Linux TV box:

```bash
cd tv-receiver
sudo ./scripts/install.sh
```

Then open TiTube on your iPhone, iPad, or Mac — your TV receiver appears automatically under **Settings → TiTube TV** and in the player’s TV menu.

For hardware decoding options (Raspberry Pi, Intel/UDOO VA-API), Wayland vs. X11, Wake-on-LAN, and language selection (`en` / `fr`), see [tv-receiver/README.md](tv-receiver/README.md) and [docs/tv-receiver.md](docs/tv-receiver.md).

---

## Running Tests

### Swift Packages (Offline)
```bash
for pkg in Core Storage YTData PlayerUI Features Playback; do
  swift test --package-path "Packages/$pkg"
done
```

### Android Modules (Offline)
```bash
./android/gradlew -p android :core:test :ytdata:test :designsystem:testDebugUnitTest :feature:testDebugUnitTest :storage:testDebugUnitTest :playback:testDebugUnitTest
```

### TV Receiver
```bash
python3 -m unittest discover -s tv-receiver/tests -v
```

---

## Languages

TiTube defaults to **English** and includes **French** out of the box:
- **Apple app**: Open `App/Resources/Localizable.xcstrings` in Xcode to edit translations or add new languages.
- **Android app**: Edit `android/designsystem/src/main/res/values/strings.xml` (EN) and `values-fr/strings.xml` (FR).
- **TV receiver**: Set `TITUBE_TV_LANG=fr` (or `en`) in `~/.config/titube-tv/config.env`, or add a language dictionary in `tv-receiver/titube_tv/i18n.py`.

---

## License

MIT License — see [LICENSE](LICENSE).
