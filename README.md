# NearDoc

Private, local-only Mac ↔ Android companion app built with native Swift (macOS) and Java (Android).

No cloud accounts, no relay servers, no tracking. Everything stays on your USB cable or local Wi-Fi network.

## Features

- **Low-Latency Screen Mirroring & Control (USB & Wi-Fi):** Open apps, click, drag, swipe, scroll, and type on your Android phone, tablet, or Chromebook directly from your Mac trackpad and keyboard.
- **Crisp USB & Wi-Fi Audio Forwarding:** Streams phone audio cleanly to your Mac—tuned with AAC 128K + 350 ms jitter buffering over Wi-Fi and Opus over USB, with automatic `--no-audio` fallback on Android 10 and older so mirroring never fails.
- **Native macOS & Android Interfaces:** Translucent macOS Sequoia vibrancy with a 3-card Bento layout, live telemetry pills, and a customizable, dockable `.hudWindow` floating **Phone Controls** bar (dock on the **Left**, **Right**, **Top**, or **Bottom**—horizontal or vertical, full labels or compact icons-only—and add, hide, or reorder 17 actions via `⚙`), paired with a clean adaptive Light/Dark One UI AMOLED companion app on Android.
- **Button & Swipe Gesture Navigation:** Supports both 3-button and Android swipe gesture navigation.
- **Two-Way Drag & Drop File Transfer:**
  - **Mac → Phone:** Drag files onto the mirrored phone window or click **Send file to phone…** (transfers at full USB 3.2 speed when plugged in, or over encrypted local Wi-Fi).
  - **Phone → Mac:** Open **📂 Phone Files (Drag to Mac)** to browse Photos, Videos, Screen Recordings, Screenshots, Downloads, and Documents across all Android brands and drag them straight into Finder—with **Pause / Resume** and **Stop** controls on both Mac and Android.
- **Two-Way Clipboard Sync:** Copy and paste seamlessly between Mac and Android (`Cmd + C` / `Cmd + V` during mirroring, or via the NearDoc companion app over Wi-Fi).
- **Integrated macOS Notification Center & Call Controls:** Receive Android notifications directly in macOS Notification Center, and accept or decline incoming calls right from your Mac.
- **Phone Camera Preview & Screen Recording:** Preview your phone's front camera (Android 12+) or record your mirrored screen to `.mp4`.
- **Convenience:** Keep your phone awake while mirroring (`--stay-awake`), seamlessly switch between Wi-Fi and USB without duplicate mirror windows, and optionally keep your phone's physical screen dark on your desk (**Keep phone screen off**, or press `⌥O` inside the mirror window anytime).

## Requirements

- **macOS:** Universal Binary — **Apple Silicon** (macOS 12.3+) and **Intel** (macOS 14.0+)
- **Android:** **Android 8.0 Oreo (API 26) through Android 15+** — phones, tablets, and Chromebooks (camera optional; audio forwarding requires Android 11+, camera preview requires Android 12+)
- **Mac CLI tools (for mirroring & USB transfer):**
  ```bash
  brew install scrcpy android-platform-tools
  ```

## Quick Start

1. **Install on Mac:** Download `NearDoc-macOS.zip` from [Releases](../../releases), unzip it, and move **NearDoc.app** to **Applications**.
   - *First launch (unsigned open-source build):* Right-click **NearDoc.app → Open**, or run `xattr -cr /Applications/NearDoc.app` if macOS Gatekeeper warns about an unidentified developer.
2. **Install on Android:** Download `neardoc-android.apk` from [Releases](../../releases) and install it on your Android device (or install over USB via `adb install -r neardoc-android.apk`).
3. **Enable USB Debugging on Android (works on Pixel, Samsung, OnePlus, Xiaomi, Motorola, Nothing, etc.):**
   - Open **Settings → About phone** (or **Software information**) and tap **Build number** 7 times.
   - Open **Settings → Developer options** and enable **USB debugging** (and **Wireless debugging** for cable-free Wi-Fi mirroring).
   - *Xiaomi / Redmi / POCO (MIUI / HyperOS):* Also enable **USB debugging (Security settings)** in Developer options to allow Mac mouse/keyboard control.
   - *Oppo / OnePlus / Realme:* If touch input is blocked, enable **Disable permission monitoring** in Developer options.
4. **Connect:**
   - Plug in via USB (a USB 3.2 data cable is recommended for fast multi-GB video transfers) and click **USB** in NearDoc, or click **Connect over Wi-Fi (No USB)** on the same local Wi-Fi network.
   - Click **Pair phone with QR** in NearDoc and scan it in the Android **NearDoc** app for encrypted Wi-Fi file transfers, clipboard sync, and macOS Notification Center alerts.

## Building from Source

### macOS (Universal Binary: `arm64` + `x86_64`)
```bash
bash scripts/build-macos.sh
```
Produces `build/NearDoc.app` and `dist/NearDoc-macOS.zip` (and `dist/NearDoc-macOS.dmg` when `hdiutil` is available).

### Android (`minSdk 26`, Android 8.0+)
Set your Android SDK path in `android/local.properties` (`sdk.dir=/path/to/Android/sdk`), then run:
```bash
bash scripts/build-android.sh
```

## Privacy & Security

See [PRIVACY.md](PRIVACY.md). NearDoc never connects to external servers; all local Wi-Fi pairing, file transfers, clipboard sync, and notification messages are encrypted end-to-end on your local network using `ND2` **AES-256-GCM** with replay protection, and pairing secrets are stored in macOS Keychain and Android Keystore.

## Trademarks & Non-Affiliation

This is an independent open-source project and is not affiliated with, endorsed by, or sponsored by Apple Inc., Google LLC, Samsung Electronics, Xiaomi, or OnePlus/OPPO. macOS is a trademark of Apple Inc. Android is a trademark of Google LLC. All other trademarks belong to their respective owners.

## License

MIT License — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
