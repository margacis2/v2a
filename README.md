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

All release assets and [SHA256SUMS.txt](https://github.com/margacis2/v2a/releases/download/v2.0.0/SHA256SUMS.txt) are published at the official [V2A 2.0.0 GitHub Release](https://github.com/margacis2/v2a/releases/tag/v2.0.0). Binary installers and APKs are distributed exclusively via GitHub Releases and are not committed to source control.

### Android Deliverables (`com.v2a.converter.v2a`)

| Target Architecture | File Name | Size | Version Code | GitHub Release SHA-256 Checksum |
|---|---|---|---|---|
| **ARM64-v8a (Recommended)** | [`V2A-arm64-v8a-release.apk`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-arm64-v8a-release.apk) | 64.46 MB | `2200` | `ced55c494441295d78bdf86002cccc5be0ebd3b5e87b31a94594ec63cabcddea` |
| **ARMv7-a (32-bit)** | [`V2A-armeabi-v7a-release.apk`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-armeabi-v7a-release.apk) | 98.59 MB | `1200` | `f3bcefd5662e57244088162bcd375b98913d8ced85b1067aeacb4a3f0927541d` |
| **x86_64** | [`V2A-x86_64-release.apk`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-x86_64-release.apk) | 72.07 MB | `4200` | `bc11324952d8243eeba2910ad4c4a31c3ad89f6df3332f1f6a95a20b0efbe57d` |
| **Universal APK** | [`V2A-universal-release.apk`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-universal-release.apk) | 231.12 MB | `200` | `a96b0d79c329b73d03e0ac4ac784c64d9d6e530c4ec45833f7ff5fb8d06e5309` |
| **Android App Bundle** | [`V2A-release.aab`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-release.aab) | 144.46 MB | `200` | `ac3efa9c2eea121e7ed39b434e029796e6162abdd9b0ef23e92cfea802c4b06a` |

> **Upgrade Note:** Automated GitHub Actions builds use ephemeral runner debug keystores unless a dedicated signing secret is provisioned; Android may require uninstalling a previous differently signed build before installing an update.

### Desktop Deliverables (`com.v2a.converter.desktop`)

| Platform | Package | Size | GitHub Release SHA-256 Checksum |
|---|---|---|---|
| **Windows x64** | [`V2A-Setup-2.0.0-x64.exe`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-Setup-2.0.0-x64.exe) | 41.91 MB | `25c64fcb14570bdc2731817b949669ae9024773204709a340e21d1c69ef6c9b2` |
| **Windows x64 (Portable)** | [`V2A-2.0.0-Windows-x64-Portable.zip`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-Windows-x64-Portable.zip) | 58.46 MB | `f5280e3a0b12ac447b6df1e8804cb2036d8ad8d06626fd190fc71b5d1d114dce` |
| **macOS Universal** | [`V2A-2.0.0-macOS.dmg`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-macOS.dmg) | 62.91 MB | `2cc9fedb75b96e496eb8c49094d4041639dc409e24a51d46fa41741997fae801` |
| **macOS Universal PKG** | [`V2A-2.0.0-macOS.pkg`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-macOS.pkg) | 57.13 MB | `70abd99c192762f2b8dc72dee925d81493d5530fb04d721d579f5183a1395a8f` |
| **Linux x64 (.deb)** | [`V2A-2.0.0-Linux-x64.deb`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-Linux-x64.deb) | 17.28 MB | `df48575e4e10dd875bc4ae29d9972f57d1c14e4028e8dda7fb4bebb9bb104170` |
| **Linux x64 (.rpm)** | [`V2A-2.0.0-Linux-x64.rpm`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-Linux-x64.rpm) | 17.30 MB | `c66243ac773e70945a7d5f4e0d9f667a12c95789eb283e093021fea3838c0c0a` |
| **Linux x64 (AppImage)** | [`V2A-2.0.0-x86_64.AppImage`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-x86_64.AppImage) | 20.17 MB | `153956764848917be84b0aee48c080be07a58d0921ae8272c4dcf58adc9b461c` |
| **Linux x64 (Portable)** | [`V2A-2.0.0-Linux-x64-Portable.tar.gz`](https://github.com/margacis2/v2a/releases/download/v2.0.0/V2A-2.0.0-Linux-x64-Portable.tar.gz) | 20.79 MB | `6fa0bb46fc84a0ff799dc822a6bcd06f2fc2fefa5750bc396e03e238a67f55b9` |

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
