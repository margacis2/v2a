# V2A Installation Guide (`v2.0.0+200`)

Welcome to **V2A — Audio Conversion Studio** (`2.0.0+200`).

---

## Android (API 24+ / Android 7.0+)

1. Open the official [V2A 2.0.0 GitHub Release](https://github.com/margacis2/v2a/releases/tag/v2.0.0).
2. Download the matching APK for your device:
   - Most modern phones (64-bit ARM): **`V2A-arm64-v8a-release.apk`**
   - Older 32-bit ARM phones: **`V2A-armeabi-v7a-release.apk`**
   - Android x86_64 tablets / Chromebooks / emulators: **`V2A-x86_64-release.apk`**
   - All architectures in one package: **`V2A-universal-release.apk`**
3. Verify the file checksum against `SHA256SUMS.txt`.
4. Tap the APK to open Android's system package installer (grant "Install unknown apps" if prompted) and confirm installation.
5. Note: In-place updates via the built-in **Settings -> About V2A -> Check for Updates** flow require matching signing certificates; if upgrading from an older build signed with a different keystore, uninstall the previous version first.

---

## Windows 10 / 11 (64-bit)

1. Download **`V2A-Setup-2.0.0-x64.exe`**, **`V2A-2.0.0-x64.msi`**, or **`V2A-2.0.0-Windows-x64-Portable.zip`** from [GitHub Releases](https://github.com/margacis2/v2a/releases).
2. Run the installer or extract the portable archive and launch `v2a.exe`.

## macOS (Apple Silicon & Intel)

1. Download **`V2A-2.0.0-macOS.dmg`** or **`V2A-2.0.0-macOS.pkg`** from [GitHub Releases](https://github.com/margacis2/v2a/releases).
2. Drag `V2A.app` into `/Applications` or run the `.pkg` installer.

## Linux (x86_64)

- **Debian / Ubuntu**: `sudo dpkg -i V2A-2.0.0-Linux-x64.deb`
- **Fedora / RHEL**: `sudo rpm -Uvh V2A-2.0.0-Linux-x64.rpm`
- **Universal AppImage**: `chmod +x V2A-2.0.0-x86_64.AppImage && ./V2A-2.0.0-x86_64.AppImage`
- **Portable**: Extract `V2A-2.0.0-Linux-x64-Portable.tar.gz` and run `./v2a`

> On Desktop Lite builds, V2A detects system `ffmpeg` and `ffprobe` from `PATH` or lets you specify custom executable paths in **Settings**. See [FFmpeg Setup Guide](FFmpeg_SETUP.md).
