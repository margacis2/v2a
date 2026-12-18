# V2A 2.0.1 — Critical Architecture Repair & Complete Media Experience

**Version:** `2.0.1+201` · **Tag Target:** `v2.0.1` · **Repository:** `https://github.com/margacis2/v2a` · **Application ID:** `com.v2a.converter.v2a`

V2A 2.0.1 repairs Android storage access, builds an in-app MediaStore + SAF media library with strict Video/Audio separation, centralizes all imported and converted media into a persistent SQLite v4 `MediaRepository` shared across Convert, Edit, Metadata, and Players, replaces the basic video preview with a full native Media3 ExoPlayer experience, upgrades the Audio Player controls, and fixes Android system Back navigation.

---

## Key Architecture Repairs & Features

1. **Android Version-Aware Storage & In-App Media Library**
   - Supports Android 14+ partial visual access (`READ_MEDIA_VISUAL_USER_SELECTED`), Android 13 (`READ_MEDIA_VIDEO` / `READ_MEDIA_AUDIO`), and Android <= 12 (`READ_EXTERNAL_STORAGE`), plus persisted SAF document & tree permissions — without `MANAGE_EXTERNAL_STORAGE` or hardcoded `/storage/emulated/0/...` output paths.
   - Added `MediaBrowserScreen` with **All**, **Videos**, **Audio**, **Recent**, and **Folders** views, lazy thumbnails, grid/list layout, search, sort, multi-select, select-all, share, and SAF import.

2. **Centralized `MediaRepository` & Automatic FFprobe Analysis**
   - Single deduplicated `MediaAsset` identity stored in SQLite v4 (`media_assets`, `shared_selection`, `external_subtitles`), shared cleanly across **Video**, **Audio**, **Convert**, **Waveform Editor**, **Metadata Editor**, and players (`SharedAssetPickerStrip`).
   - Automatic FFprobe media inspection and `MediaDetailsScreen` showing container format, resolution, frame rate, video/audio codecs and bitrates, audio tracks, and subtitle streams.

3. **Native Media3 ExoPlayer Video Player & Upgraded Audio Player**
   - `NativeVideoPlayerFactory.kt` + `VideoPlayerScreen`: Play/pause, seekable timeline, `-10s`/`+10s`, double-tap seeking, `0.25x–2.0x` playback speeds, Fit/Fill/Original aspect modes, fullscreen + orientation lock toggle, swipe brightness & volume gestures, Picture-in-Picture, resume playback position, live multi-audio track switching, and embedded + SAF `.srt`/`.vtt`/`.ass`/`.ssa` subtitles with sync offset and styling.
   - Upgraded `AudioPlayerScreen` + `AudioPlayerService` with `MediaAsset` queues, `content://` URI playback, seekable waveform scrub bars, volume/mute controls, queue bottom sheet, and lock-screen/notification media controls.

4. **5-Tab Shell Navigation & Hierarchical Android Back Handling**
   - Updated bottom navigation to **Home**, **Video**, **Audio**, **Tools**, and **Library**, with `PopScope` Back unwinding across selection modes, folders, search, section sub-tabs, tab history, and double-back confirmation at Home.

5. **Clean Identity & UI Polish**
   - Removed developer name attribution throughout UI strings, settings/about cards, tests, installer scripts, and documentation.

---

## Verified Local Android Release Builds (`2.0.1+201`, Local Build Directory)

*(Note: Release APK artifacts are verified locally and are excluded from Git source control; GitHub Release publication is intentionally deferred until on-device integration testing and release authorization are completed.)*

| Architecture / Artifact | Version Code | Size | SHA-256 Checksum |
|---|---|---|---|
| **ARM64-v8a** (`app-arm64-v8a-release.apk`) | `2201` | 66.00 MB (`69,204,640` B) | `594d569d4e83cc599f5917c9a08e4b4e3e0f9898d8ba5eda5d91fe77461a95ee` |
| **ARMv7-a** (`app-armeabi-v7a-release.apk`) | `1201` | 100.12 MB (`104,979,152` B) | `d7768e086f2b2501d221c288b2c62ed869ede51e0aaff6879fe8ac4968cb4de7` |
| **x86_64** (`app-x86_64-release.apk`) | `4201` | 73.61 MB (`77,183,411` B) | `e0e4fd41b25dee51153b602c298b68f63fcd47092503884c051bb223f7cea83b` |
| **Universal APK** (`app-release.apk`) | `201` | 233.39 MB (`244,729,139` B) | `4b5ff9651ec4d6343b6a9efcf369d601e06024d18a9641564c78a7b644e96817` |

**Local APK Signing Certificate (`apksigner verify`):** `CN=Android Debug` (SHA-256: `b031b6f6bd6fa680c1c19c60978c3fea0a1bbc54c875f4583d2ca77284cc993e`)
