# V2A — Audio Conversion Studio (`2.0.0+200`)

<p align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" height="96" alt="V2A Logo" />
</p>

<p align="center">
  <b>Privacy-first Video-to-Audio Conversion, Waveform Editing, and Audio Processing Studio for Android and Desktop.</b><br>
  Maintained by <b>TAMILSELVAN</b> (<a href="https://github.com/margacis2">@margacis2</a>)
</p>

<p align="center">
  <a href="https://github.com/margacis2/v2a/releases/tag/v2.0.0"><img src="https://img.shields.io/badge/Release-v2.0.0-blue?style=flat-square" alt="Latest Release v2.0.0" /></a>
  <img src="https://img.shields.io/badge/Platform-Android%20|%20Windows%20|%20macOS%20|%20Linux-brightgreen?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/Android%20App%20ID-com.v2a.converter.v2a-success?style=flat-square" alt="Android ID" />
  <img src="https://img.shields.io/badge/Desktop%20App%20ID-com.v2a.converter.desktop-blueviolet?style=flat-square" alt="Desktop ID" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/Code-MIT-blue?style=flat-square" alt="MIT Code" /></a>
  <img src="https://img.shields.io/badge/FFmpeg-GPLv3-purple?style=flat-square" alt="FFmpeg GPLv3" />
</p>

---

## Release Downloads (Version `2.0.0+200`)

All release assets and verification checksums are published at the official [V2A 2.0.0 GitHub Release](https://github.com/margacis2/v2a/releases/tag/v2.0.0).

### Android Deliverables (`com.v2a.converter.v2a`)

| Target Architecture | File Name | Size | Version Code | SHA-256 Checksum |
|---|---|---|---|---|
| **ARM64-v8a (Recommended)** | `V2A-arm64-v8a-release.apk` | 64.46 MB | `2200` | `c437126fa3c4a3cb59d392b1c7c915652a8c0d5bb560fe2cabc5d6077c7e4184` |
| **ARMv7-a (32-bit)** | `V2A-armeabi-v7a-release.apk` | 98.59 MB | `1200` | `76039f7b17f88853f7394eee95215586036a5da7e5d7214c6928b0f3a1b53fd6` |
| **x86_64** | `V2A-x86_64-release.apk` | 72.07 MB | `4200` | `f73fb863f2adc2d5b6403cd79e212a9233b08c17e65101fa30f1e00190d035fc` |
| **Universal APK** | `V2A-universal-release.apk` | 231.12 MB | `200` | `74107cf3d8fa654766b8d7e279a909869301dfc458afd512c544bca6e6dc901b` |
| **Android App Bundle** | `V2A-release.aab` | 144.45 MB | `200` | `d89f2546772c278f1e9b941a1e03fc4571e5effcac3356eca12e5dddc91b312d` |

> **Upgrade Note:** Locally verified Android release builds are signed with the Android Debug keystore (`SHA-256: b031b6f6bd6fa680c1c19c60978c3fea0a1bbc54c875f4583d2ca77284cc993e`). Because automated GitHub Actions builds use ephemeral runner debug keystores unless a dedicated signing secret is provisioned, Android may require uninstalling a previous CI-signed APK before installing a differently signed build.

### Desktop Deliverables (`com.v2a.converter.desktop`)

Desktop binaries (`.exe`, `.msi`, `.zip`, `.dmg`, `.pkg`, `.deb`, `.rpm`, `.AppImage`, `.tar.gz`) are built and packaged through the multi-platform GitHub Actions release pipeline (`.github/workflows/desktop_release.yml`).

---

## Core Architecture & Features in V2A 2.0.0

### 1. Material 3 Studio Interface & Themes
- **4-Tab Mobile Navigation Shell**: **Home**, **Studio** (`Convert`, `Editor`, `Metadata`), **Queue**, and **Library**, paired with a persistent mini-player bar and app-bar **Settings & Updates** access.
- **Desktop Studio Shell**: 8-item native sidebar synchronized with the unified conversion planner, waveform editor engine, lossless tag editor, theme system, and GitHub release updater.
- **Four Theme Modes**: Light, Dark, **AMOLED Black** (`#000000`), and System default.

### 2. Smart Conversion Planner & Expanded Engine
- **8 Output Formats**: **MP3** (`libmp3lame`), **AAC (ADTS)** (`aac`), **M4A (AAC)** (`ipod`), **WAV** (`pcm_s16le`), **FLAC** (`flac`), **Opus** (`libopus`), **OGG Vorbis** (`libvorbis`), and **AIFF** (`pcm_s16be`).
- **Smart Conversion Planner** (`SmartConversionPlanner`):
  - Displays selected processing method (`Fast Stream Copy`, `Lossless Conversion`, `High-Quality Encoding`, `Standard Encoding`) with compatibility warnings before execution.
  - Strictly disables stream copy (`-c:a copy`) when target container/codec mismatches or when DSP/trim filters are enabled.
  - Enforces Opus sample-rate constraints (`8/12/16/24/48 kHz`) and MP3 stereo channel caps (`<= 2` channels).
- **Strict 7-Stage Lifecycle & Verification**:
  - `QUEUED -> VALIDATING -> INSPECTING -> PREPARING -> RUNNING -> FINALIZING -> COMPLETED` (plus `PAUSED`, `CANCELLED`, `FAILED`, `INTERRUPTED`, `WAITING_FOR_STORAGE`).
  - Uses atomic temporary staging and **mandatory FFprobe verification** before marking any job completed.

### 3. Authentic Waveform Audio Editor
- Decodes genuine PCM peaks via `WaveformService` (streaming stdout pipe on desktop; chunked raw read on Android) with SHA-256 disk & memory caching — never displays fabricated waveforms.
- Supports `1x–20x` timeline zoom + pan, draggable trim handles, millisecond timestamp editing (`MM:SS.mmm`), multi-region split/merge, per-region fade-in/fade-out envelopes, 50-step Undo/Redo, and external file merging.

### 4. Audio Processing Studio
- Optional FFmpeg DSP chain with **10-band graphic EQ** (`31 Hz`–`16 kHz` + presets), **Bass & Treble shelves**, **Volume Gain** (`-24` to `+24 dB`), **EBU R128 Loudness Normalization** (`-16 LUFS`), **FFT Noise Reduction** (`afftdn`), **Silence Trimming** (`silenceremove`), **Fade In/Out**, and **Channel Routing** (Stereo Downmix, Mono Sum, Left Only, Right Only, Swap L/R).

### 5. Lossless Audio Metadata & Artwork Editor
- Edits Title, Artist, Album, Genre, Year, Track #, and embedded front cover artwork (ID3, Vorbis Comments, MP4 `ipod` atoms) via stream copy without audio re-encoding, creating a separate tagged copy by default.

### 6. Bounded Batch Queue & Audio Library
- Configurable bounded parallel workers (`1–4` jobs) with Android thermal status awareness, pause/resume queue control, per-job cancellation, failure diagnostics viewer, bulk removal, and SQLite v3 recovery on restart.
- Organized **Audio Library** with search, format filter chips, sorting, Playlists (`playlists` + `playlist_items`), Recently Played (`playback_history`), FFprobe inspector, safe collision-free rename, format folder organizer, SHA-256 + filename duplicate detector, and integrated `just_audio` + `audio_service` player with lock-screen & notification controls.

### 7. Android Integration & GitHub Update Checker
- Native **Android Share Sheet & Open-With** (`ACTION_SEND`, `ACTION_SEND_MULTIPLE`, `ACTION_VIEW`), SAF content URI resolution, `ConversionForegroundService` (`mediaProcessing` & `dataSync` foreground service types), `StatFs` real storage & thermal telemetry, and MediaStore Music export.
- Official **GitHub Update Checker** querying `https://api.github.com/repos/margacis2/v2a/releases/latest` with strict SemVer 2.0.0 + prerelease comparison, API rate-limit/offline/cache handling, ABI APK selection, HTTPS streaming download progress, ZIP header + SHA-256 digest + Android package/certificate continuity verification, and standard Android `FileProvider` install confirmation UI.

---

## Privacy & Offline-First Guarantee

- 100% local processing: all media inspection, conversion, waveform decoding, DSP filtering, and metadata editing happen locally on device.
- No accounts, no telemetry, no advertisements, and no media uploads.
- Network requests occur strictly for official GitHub update checks (`https://api.github.com/repos/margacis2/v2a/...`) initiated manually or via the opt-in Settings toggle.

---

## Building from Source

```bash
git clone https://github.com/margacis2/v2a.git
cd v2a
flutter pub get

# Static analysis & unit/widget/FFmpeg E2E tests (requires ffmpeg/ffprobe in PATH for E2E tests)
flutter analyze --no-fatal-infos lib test integration_test
flutter test -j 1

# Android release artifacts
flutter build apk --split-per-abi --release --android-skip-build-dependency-validation
flutter build apk --release --android-skip-build-dependency-validation
flutter build appbundle --release --android-skip-build-dependency-validation

# Desktop release artifacts (on matching OS toolchains)
flutter build windows --release
flutter build macos --release
flutter build linux --release
```

---

## License

- **Application Source Code**: [MIT License](LICENSE).
- **Bundled FFmpeg Components**: Uses `ffmpeg_kit_flutter_new` (`ffmpeg-kit-full-gpl`) distributed under **GNU General Public License v3.0 (GPLv3)**; complete distributed binaries carrying GPLv3 FFmpeg libraries are subject to GPLv3 obligations.

---

**Developer:** TAMILSELVAN · [GitHub Profile](https://github.com/margacis2) · [Repository](https://github.com/margacis2/v2a) · [Releases](https://github.com/margacis2/v2a/releases)
