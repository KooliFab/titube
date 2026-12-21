# Agent Guidelines — TiTube

> If a gitignored `AGENTS.local.md` exists in the repository root, read it for local device/deployment instructions — never commit or reference its contents in tracked files or commit messages.

## Public Repository & Privacy
- This repository is **public**. Never commit secrets, personal IPs, hostnames, MAC addresses, usernames, Apple `DEVELOPMENT_TEAM`, personal bundle IDs, OAuth keys, or local state/cache files.
- Keep all machine-specific Apple build settings in `App/Config/Local.xcconfig` (gitignored), Android build/signing/OAuth settings in `android/local.properties` (gitignored), and Linux TV receiver overrides in `~/.config/titube-tv/config.env`.
- Never commit `__pycache__/`, `*.pyc`, `DerivedData/`, `android/**/build/`, `android/.gradle/`, keystores (`*.jks`/`*.keystore`), or temporary test/draft notes.

## Language, Localization & Positioning
- Write all code, comments, commit messages, PR descriptions, docs, and source UI strings in **English**.
- Keep multilingual support up to date: whenever you add or edit user-facing text, update `App/Resources/Localizable.xcstrings` (EN + FR) for the Apple app, `android/designsystem/src/main/res/values{,-fr}/strings.xml` (EN + FR) for the Android app, and `tv-receiver/titube_tv/i18n.py` (EN + FR) for the TV receiver.
- Position TiTube strictly as a **native multiplatform media player & LAN TV streaming receiver**. Never use "ad-free YouTube" or "ad blocker" phrasing in code, UI, docs, or commits.
- Keep naming hardware-agnostic ("TiTube TV" / "TV receiver") — never hardcode board-specific names (e.g. UDOO) in UI or generic scripts.

## TV Receiver Portability (`tv-receiver/`)
- Keep `tv-receiver/` generic for Linux and Raspberry Pi (x86_64 & ARM): default `TITUBE_TV_HWDEC=auto-safe`, no forced `LIBVA_DRIVER_NAME`, dynamic `$HOME`, Wayland fallback + X11 embedding, conditional `seco-cec`, and both PipeWire/PulseAudio and ALSA (`vc4-hdmi` / HDA) support.

## Git Workflow (Public vs. Dev)
- Never `git push` to `origin` (`main`) without explicit user confirmation.
- Develop work-in-progress or experimental features on dedicated branches (`feat/...`). Only merge clean, squashed/reviewed commits into `main`.
- Before committing, review `git diff --cached` for any accidental personal data and verify `git status` is clean.

## Verification
- After Apple changes: run affected `swift test --package-path Packages/<pkg>` suites and verify Xcode builds cleanly.
- After `android/` changes: run `./android/gradlew -p android :core:test :ytdata:test :storage:testDebugUnitTest :playback:testDebugUnitTest :app:assembleDebug`.
- After `tv-receiver/` changes: run `bash -n tv-receiver/scripts/*.sh` and `python3 -m unittest discover -s tv-receiver/tests -v`.
