# Architecture Overview

TiTube consists of native Apple (Swift 6) and Android (Kotlin / Jetpack Compose) applications paired with a lightweight Linux TV streaming receiver communicating over HTTP + Bonjour/mDNS on the local network.

## Apple App Packages

```text
App (Navigation shells, App Intents, Commands, OAuth)
 ├── Features      (Home, Search, Music, Channel, Library, Settings)
 ├── PlayerUI      (Video HUD, Mini-Player, Music Full Player, TV Session UI)
 ├── Playback      (AVPlayer controller, Web fallback, Offline library, RemoteTVClient)
 ├── Storage       (SwiftData models, Watch history, Takeout CSV)
 ├── YTData        (Catalog & Music parsers, Atom feed cache, Account switcher)
 ├── DesignSystem  (Theme, Adaptive layout, Cards, Glass surfaces)
 └── Core          (Domain models & protocols — zero UI/network dependencies)
```

### Key Design Choices

- **Protocol-first boundaries (`Core`)**: Views and feature modules depend on narrow protocols (`PlayerControlling`, `LibraryStore`, `VideoCatalog`, `MusicCatalog`, `OfflineLibrary`, `RemoteTVCasting`) so every package can be unit-tested offline with deterministic mocks.
- **Single player ownership (`Playback`)**: `PlayerController` owns a single `AVPlayer` instance and stable video layer across portrait, landscape, mini-player, Picture-in-Picture, and macOS window transitions.
- **On-device storage (`Storage`)**: Subscriptions, watch history, Watch Later items, and resume timestamps are stored locally with SwiftData.
- **Local config separation (`App/Config`)**: `Base.xcconfig` contains safe public defaults and optionally includes a gitignored `Local.xcconfig` for developer signing, custom bundle IDs, and optional Google OAuth keys.

## Android App Modules (`android/`)

Mirrors the Apple package graph with strict one-way dependencies and pure JVM unit testing:

```text
:app          (Composition root, MainActivity, Adaptive Shell, WebView Home, OAuth, Intents)
 ├── :feature       (Search, Channel, Subscriptions, Library, Music, Car menus, Settings)
 ├── :playerui      (Video HUD, Mini-Player, Video Tabs, Comments, Music Player, TV Remote)
 ├── :playback      (Media3 ExoPlayer, MediaLibraryService, NewPipe/InnerTube resolver, SimpleCache, WorkManager offline, RemoteTVClient)
 ├── :storage       (Room SQLite database, DataStore settings, Takeout CSV)
 ├── :ytdata        (InnerTube WEB & WEB_REMIX parsers, Atom feed cache, Data API v3 clients)
 ├── :designsystem  (TiTubeTheme, Adaptive layout, Cards, Coil 3 cache, EN/FR resources)
 └── :core          (Pure Kotlin JVM models, contracts, VideoTabs state machine, link parser)
```

### Playback Outside the App

The notification, the lock screen, headsets, assistants, and Android Auto all go through one media session:

- **`QueueSessionPlayer`** shows the system the whole queue, while `ExoPlayer` only holds the current track, and sends every command to `TiTubePlayerController`, which stays the one place where playback is decided.
- **`MusicSession`** answers browsing, search, and voice requests, and keeps the like, shuffle, and repeat buttons current. Browsing shows what has been listened to, so it is limited to the system, cars, and apps trusted with notifications.
- **`CarMusicMenu`** (`:feature`) builds the pages from the library, the downloads, and the catalog, behind the `MusicBrowsing` contract. The id of a row describes it in full, so a car can send it back after the app has restarted.
- **`ArtworkProvider`** (`:designsystem`) serves artwork as `content://` addresses, the only ones cars accept, for the hosts artwork comes from.

Nobody may be looking at the screen, so tracks that fail are skipped, playback stops after three in a row, and the queue is saved to come back paused at the next launch.

## LAN TV Streaming Protocol

1. **Discovery**: The Linux receiver publishes `_titube._tcp` (port `8765`) through Avahi. `RemoteTVClient` discovers devices with `Network.framework` (`NWBrowser`) and also supports manual IP/hostname entry.
2. **Control API**: Simple JSON over HTTP (`GET /info`, `GET /status`, `GET /history`, `GET /search`, `POST /play`, `POST /queue`, `POST /toggle`, `POST /seek`, `POST /volume`, `POST /speed`, `POST /next`, `POST /stop`, `POST /tv/on`, `POST /tv/off`).
3. **Security**: Intended for trusted private LANs. Supports an optional shared secret (`TITUBE_TV_TOKEN`) sent via `X-TiTube-Token` or `Authorization: Bearer <token>`, restricted UFW LAN rules, and user-private IPC sockets (`~/.local/state/titube-tv-mpv.sock`). To stop web pages from driving the receiver, it refuses requests addressed to an unknown host name (DNS rebinding), POSTs from a foreign `Origin`, and LAN POSTs whose body is not `application/json` (cross-site form posts).
