# V2A 2.0.0 — Audio Conversion Studio

**Version:** `2.0.0+200` · **Tag:** `v2.0.0` · **Maintainer:** TAMILSELVAN (`https://github.com/margacis2`)  
**Repository:** `https://github.com/margacis2/v2a` · **Application ID:** `com.v2a.converter.v2a`

V2A 2.0.0 transforms the application into a lightweight, privacy-focused, offline-first Video-to-Audio Conversion and Audio Editing Studio across Android and Desktop, with an upgraded Material 3 UI, 8 output formats, Smart Conversion Planner, genuine waveform multi-region editor, 10-band EQ & FFT noise reduction studio, lossless metadata editor, organized Audio Library with lock-screen playback, Android Share/Foreground Service integration, and an official GitHub release update checker.

---

## Highlights & New Features

- **Material 3 Studio UI + 4 Themes**: Unified 4-tab Android shell (**Home**, **Studio**, **Queue**, **Library**) with Light, Dark, **AMOLED Black**, and System themes, synced with Desktop Studio UI.
- **8 Output Formats & Smart Conversion Planner**: Added **M4A (ipod)** and **AIFF (`pcm_s16be`)** alongside MP3, AAC, WAV, FLAC, OGG Vorbis, and Opus, with automatic compatibility checks, CBR/VBR support, and explicit processing method badges.
- **Authentic Waveform Audio Editor**: Genuine PCM peak decoding and SHA-256 disk caching, `1x–20x` zoom + pan, draggable handles, millisecond timestamp editing, split, fade envelopes, 50-step Undo/Redo, and seamless segment/file merging.
- **Audio Processing Studio**: 10-band equalizer (`31 Hz–16 kHz` + presets), Bass/Treble shelves, FFT noise reduction (`afftdn`), EBU R128 loudness normalization, silence detection & trimming, and channel routing.
- **Lossless Metadata & Artwork Editor**: Edits ID3, Vorbis Comments, and MP4 tags plus cover art via stream copy without audio re-encoding.
- **Bounded Batch Queue**: Configurable concurrency (`1–4` workers), pause/resume queue, cancel single/all, retry failed/interrupted, multi-select bulk delete, folder import, speed & ETA metrics, failure diagnostic sheet, and SQLite v3 crash recovery.
- **Organized Audio Library & Background Player**: Search, format filters, sorting, persistent Playlists, Recently Played, FFprobe file details, collision-free rename, format folder organizer, SHA-256/filename duplicate detection, and `audio_service` lock-screen & notification controls.
- **Android Native Integration**: Share Sheet / Open-With intent filters, `ConversionForegroundService`, native `StatFs` storage and thermal status reporting, and `MediaStore` export.
- **Official GitHub Update Checker**: SemVer 2.0.0 comparison against `https://api.github.com/repos/margacis2/v2a/releases/latest`, offline/rate-limit resilience, response caching, ABI APK selection, download progress, ZIP/SHA-256/certificate validation, and standard Android install confirmation.

---

## Key Bug Fixes

1. Corrected microsecond vs millisecond progress parsing (`out_time_ms`) in `DesktopMediaEngine` that caused premature 99% progress jumps.
2. Eliminated `-b:a 0k` invalid bitrate flags and corrected fade-out timing calculations on trimmed exports.
3. Added pre-spawn cancellation guards, awaited stdout/stderr streams cleanly, and added mandatory FFprobe verification before completing any job.
4. Fixed memory leaks across controller disposals, player stream subscriptions, and performance monitor subscriptions.
5. Removed fabricated `128 GB` storage fallback and `Random()` visualizer bars.
6. Eliminated concurrent `_isWritable` temporary filename collisions in `OutputManager` and repaired SQLite v3 state recovery across all active lifecycle stages.
7. Fixed responsive layout overflows across narrow viewports (`320px–360px`).

---

## Performance & APK Optimization Notes

- Material Icons font asset was tree-shaken in release builds (`1,645,184` bytes -> `23,328` bytes, **98.6% reduction**), unused `cupertino_icons` removed, and Android R8 code/resource shrinking enabled.
- Split-per-ABI builds (`arm64-v8a`, `armeabi-v7a`, `x86_64`) keep recommended ARM64 downloads at **64.46 MB** while preserving full FFmpeg video/audio decoding, MJPEG thumbnail extraction, and all DSP filters under GPLv3 compliance.
- Bounded worker concurrency, thermal throttling checks, streaming pipe PCM waveform extraction, and SHA-256 waveform caching minimize RAM/CPU spikes on mobile hardware.

---

## Android Release Deliverables (`dist/android/`)

| Architecture / Artifact | Filename | Size | Version Code | SHA-256 Checksum |
|---|---|---|---|---|
| **ARM64-v8a (Recommended)** | `V2A-arm64-v8a-release.apk` | 64.46 MB (`67,591,886` B) | `2200` | `c437126fa3c4a3cb59d392b1c7c915652a8c0d5bb560fe2cabc5d6077c7e4184` |
| **ARMv7-a (32-bit)** | `V2A-armeabi-v7a-release.apk` | 98.59 MB (`103,382,782` B) | `1200` | `76039f7b17f88853f7394eee95215586036a5da7e5d7214c6928b0f3a1b53fd6` |
| **x86_64** | `V2A-x86_64-release.apk` | 72.07 MB (`75,570,657` B) | `4200` | `f73fb863f2adc2d5b6403cd79e212a9233b08c17e65101fa30f1e00190d035fc` |
| **Universal APK** | `V2A-universal-release.apk` | 231.12 MB (`242,346,333` B) | `200` | `74107cf3d8fa654766b8d7e279a909869301dfc458afd512c544bca6e6dc901b` |
| **Android App Bundle** | `V2A-release.aab` | 144.45 MB (`151,471,669` B) | `200` | `d89f2546772c278f1e9b941a1e03fc4571e5effcac3356eca12e5dddc91b312d` |

**Android Signing Certificate (local build verification):** `C=US, O=Android, CN=Android Debug` (SHA-256: `b031b6f6bd6fa680c1c19c60978c3fea0a1bbc54c875f4583d2ca77284cc993e`).

---

## Known Issues & Environment Notes

- **Signing Certificate Continuity Across Builds**: Locally compiled APKs use the local debug signing certificate (`b031b6f6...`), whereas previous CI releases were signed with an ephemeral GitHub Actions debug keystore (`1ae60385...` observed on prior v1.2.3 device install). In-place upgrades require identical signing certificates; users switching between CI-signed and locally signed builds must uninstall the old build first.
- **Physical Device & Desktop Native Build Scope**: See `V2A_2.0_TEST_REPORT.md` for full scope details — automated desktop VM unit/widget/FFmpeg E2E tests (`65` tests) and release Android APK/AAB + `aapt2`/`apksigner` checks executed cleanly, while the previously inspected Android 15 phone (`SHRK425CB028608`) disconnected prior to release installation and native desktop installers require CI/OS-native C++/Xcode/GTK toolchains.
