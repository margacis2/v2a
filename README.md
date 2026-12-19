# V2A — Audio Conversion Studio (`2.0.2+202`)

<p align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" height="96" alt="V2A Logo" />
</p>

<p align="center">
  <b>Privacy-first Video-to-Audio Conversion, Native Rust/C++ Performance Engine, AI Speech Enhancement, Media Library, and Media3 Playback Studio for Android and Desktop.</b><br>
  Project Repository: <a href="https://github.com/margacis2/v2a">github.com/margacis2/v2a</a>
</p>

<p align="center">
  <a href="https://github.com/margacis2/v2a/releases"><img src="https://img.shields.io/badge/Releases-v2.0.0%20%7C%202.0.1%20%7C%202.0.2-blue?style=flat-square" alt="Releases" /></a>
  <img src="https://img.shields.io/badge/Platform-Android%20|%20Windows%20|%20macOS%20|%20Linux-brightgreen?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/Android%20App%20ID-com.v2a.converter.v2a-success?style=flat-square" alt="Android ID" />
  <img src="https://img.shields.io/badge/Desktop%20App%20ID-com.v2a.converter.desktop-blueviolet?style=flat-square" alt="Desktop ID" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/Code-MIT-blue?style=flat-square" alt="MIT Code" /></a>
  <img src="https://img.shields.io/badge/FFmpeg-GPLv3-purple?style=flat-square" alt="FFmpeg GPLv3" />
</p>

---

## Release Status (`2.0.2+202`)

- **Current Source Version:** `2.0.2+202` (`Android` Application ID: `com.v2a.converter.v2a` · `Desktop` ID: `com.v2a.converter.desktop`)
- **Official Published Releases:** [github.com/margacis2/v2a/releases](https://github.com/margacis2/v2a/releases) (Binary APK/AAB and desktop installer packages are distributed exclusively through GitHub Releases / GitHub Actions and are never committed to source control.)

---

## What's New in V2A 2.0.2

- **Audio Studio Loading, Deletion & Dedup Repair**: Replaced blocking scans with `MediaLibraryLoadState` incremental loading, SQLite v5 `dismissed_assets` persistence (deleted files never reappear on rescan), `Isolate.run` SHA-256 deduplication, and paginated lists (`60` items/page).
- **Rust Core + C/C++ NDK DSP (`native/v2a_core`, `native/v2a_dsp`)**: Added thread-safe Rust job scheduler, adaptive 4 GB / 6 GB / 8 GB+ RAM & thermal concurrency policies, native PCM waveform peak extraction, RBJ biquad/dynamics DSP, and RNNoise C99 speech denoising (`-DUSE_WEIGHTS_FILE=1`, `16 KiB` ELF alignment).
- **Real-Time Device Resource Monitor (`DeviceResourcePanel`)**: Live RAM, app memory, CPU %, thermal status, battery, and storage telemetry in Settings and Studio Convert.
- **AI Audio Enhancement Studio & Model Manager (`AiStudioScreen`, `AiModelManager`)**: Offline noise removal, real DSP Voice Styles, A/B Original vs Enhanced preview, before/after waveforms, and SHA-256-verified model downloads (RNNoise, DeepFilterNet3, GTCRN).
- **Voice & Audio Recorder + Categorized Tools Catalogue**: Native Android `MediaRecorder` sheet (`M4A/MP3/WAV`, pause/resume, live meter) and 7-category searchable Tools Catalogue.
- **Non-Stacking Audio Player & Persistent Mini-Player**: Modal full player with live mini-player progress bar and explicit Stop/Close.

---

## What Was Fixed & Implemented in V2A 2.0.1

### 1. Android Version-Aware Storage Permissions & In-App Media Browser
- **Granular Media Permissions (`MediaStorageHelper.kt`, `MediaStorageBridge`)**:
  - **Android 14+ (API 34+)**: Checks `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`, and `READ_MEDIA_VISUAL_USER_SELECTED` partial visual access without nagging loops or policy-violating `MANAGE_EXTERNAL_STORAGE`.
  - **Android 13 (API 33)**: Requests `READ_MEDIA_VIDEO` and `READ_MEDIA_AUDIO`.
  - **Android 12 and below (API <= 32)**: Requests `READ_EXTERNAL_STORAGE`.
  - **Interactive Permission Flow (`PermissionGateCard`)**: Explains local offline-first access, handles denied / partial / permanently-denied recovery (retry or Android Settings shortcut), and provides **Storage Access Framework (`ACTION_OPEN_DOCUMENT`)** import and **SAF custom output directory (`ACTION_OPEN_DOCUMENT_TREE`)** with persisted URI permissions.
- **Full In-App Media Browser (`MediaBrowserScreen`)**:
  - Dedicated views for **All**, **Videos**, **Audio**, **Recent**, and **Folders** (`Downloads`, `Camera`, `Screen Recordings`, `Converted`, `Imported`, etc.) scanned lazily page-by-page from Android `MediaStore` without loading full files/thumbnails into RAM.
  - Supports grid/list toggle, search, multi-criteria sort, lazy disk-cached thumbnails, multi-select, select all, pull-to-refresh, bulk share, and safe library removal.

### 2. Centralized `MediaRepository` & Unified Workspace Sharing
- **`MediaRepository` + SQLite v4 (`DatabaseService`, `MediaAsset`)**:
  - Every `MediaStore` item, SAF document, Android Share/Open-With item, or converted/edited output gets a single deterministic canonical `MediaAsset` identity stored in SQLite (`media_assets`, `shared_selection`, `external_subtitles`).
  - Strict separation of **Video Library** (`MediaCategory.video`) and **Audio Library** (`MediaCategory.audio`): video files remain in the Video Library while exposing all internal audio & subtitle streams to **Convert**, **Audio Editor**, **Video Player**, **Metadata Editor**, and **Media Details** (`SharedAssetPickerStrip`). Extracted audio registers automatically into the **Audio Library**.
- **Automatic FFprobe Media Analysis (`MediaMetadataService`, `MediaDetailsScreen`)**:
  - Automatically probes resolution, frame rate, video codec/bitrate, container format, multi-track audio codecs/sample rates/channels, embedded subtitle streams, and ID3/MP4/Vorbis metadata/artwork cleanly over both local paths and Android `content://` SAF parameters, caching analysis until file size or modified timestamp changes.

### 3. Media3 Video Player & Upgraded Audio Player
- **Media3 ExoPlayer Video Player (`NativeVideoPlayerFactory.kt`, `VideoPlayerScreen`)**:
  - Real `androidx.media3:media3-exoplayer` + `media3-ui` `PlayerView` supporting `content://` URIs cleanly.
  - Full controls: play/pause, seekable timeline, drag-to-seek, `-10s`/`+10s` rewind/forward, double-tap seek, playback speed (`0.25x`–`2.0x`), fullscreen orientation toggle, Fit / Fill / Original aspect-ratio modes, swipe brightness & volume gestures, mute, auto-hiding overlay controls, Picture-in-Picture (`onPictureInPictureModeChanged`), playback position restoration, live multi-audio track switching, and embedded + external SAF `.srt`/`.vtt`/`.ass`/`.ssa` subtitles with live time-sync offset (`SubtitleSyncHelper`), font scaling, vertical position, and color styling.
- **Upgraded Audio Player (`AudioPlayerService`, `AudioPlayerScreen`)**:
  - Supports `MediaAsset` queues and `content://` URIs via `just_audio` + `audio_service` notification & lock-screen controls, authentic PCM seekable waveform scrubbing, album artwork/tags display, `0.5x`–`2.0x` speed, repeat/shuffle, volume/mute control, queue manager sheet, audio focus & headphone-disconnect interruption handling, and saved playback position restoration.

### 4. 5-Tab Studio Navigation & Proper Android Back Navigation
- **5 Bottom Navigation Tabs (`MainNavigationShell`)**: **Home**, **Video**, **Audio**, **Tools**, and **Library**, plus Persistent Mini Audio Bar, active Batch Queue shortcut badge, and Settings/Updates in the app bar.
- **Hierarchical Back Handling (`PopScope`)**: Pressing Back no longer exits V2A abruptly from inner views or tabs. Back unwinds step-by-step: fullscreen/dialog -> multi-select -> folder view -> search filter -> section sub-tab -> tab history -> Home root (requiring a double-back press confirmation to exit).

### 5. Core Studio Conversion, Waveform Editor, DSP & GitHub Updater
- **8 Output Formats & Smart Conversion Planner**: **MP3** (`libmp3lame`), **AAC (ADTS)** (`aac`), **M4A** (`ipod`), **WAV** (`pcm_s16le`), **FLAC** (`flac`), **Opus** (`libopus`), **OGG Vorbis** (`libvorbis`), and **AIFF** (`pcm_s16be`), with 7-stage verified lifecycle (`QUEUED -> VALIDATING -> INSPECTING -> PREPARING -> RUNNING -> FINALIZING -> COMPLETED`), bounded parallel workers (`1–4`), and mandatory FFprobe output verification.
- **Authentic Waveform Editor & Lossless Metadata Editor**: Genuine PCM peak decoding with stream-selection support for multi-track videos, temporary audio preview extraction for video files, `1x–20x` zoom, multi-region split/merge, fades, 50-step Undo/Redo, and explicit confirmation before overwriting originals during stream-copy metadata/artwork edits.
- **Official GitHub Release Checker**: Queries `https://api.github.com/repos/margacis2/v2a/releases/latest` with strict SemVer 2.0.0 comparison, offline/rate-limit/cache handling, ABI matching, and verified APK download/install confirmation.

---

## Privacy & Offline-First Guarantee

- 100% local processing: media scanning, FFprobe inspection, conversion, waveform decoding, DSP filtering, video/audio playback, and metadata editing run locally on device.
- No accounts, no analytics, no telemetry, no advertisements, and no media uploads.
- Network access is used exclusively for user-triggered or opt-in periodic checks against `https://api.github.com/repos/margacis2/v2a/...`.

---

## Building & Testing from Source

```bash
git clone https://github.com/margacis2/v2a.git
cd v2a
flutter pub get

# Static analysis & automated unit/widget test suite
flutter analyze --no-fatal-infos lib test integration_test
flutter test -j 1

# Android device integration tests (with USB debugging device connected)
flutter test integration_test/device_e2e_test.dart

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
- **Bundled FFmpeg Components**: Uses `ffmpeg_kit_flutter_new` (`ffmpeg-kit-full-gpl`) distributed under **GNU General Public License v3.0 (GPLv3)**; distributed binaries carrying GPLv3 FFmpeg libraries are subject to GPLv3 obligations.

---

[GitHub Profile](https://github.com/margacis2) · [Repository](https://github.com/margacis2/v2a) · [Releases](https://github.com/margacis2/v2a/releases)
