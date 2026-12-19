# Changelog

All notable changes to **V2A — Audio Conversion Studio** are documented in this file.

## [2.0.2+202] — 2026-12-19

### Added
- **Rust Core FFI (`native/v2a_core`) & C/C++ NDK DSP (`native/v2a_dsp`)**: Added thread-safe Rust conversion job scheduler, adaptive RAM/thermal resource policy (`LowMemory`, `Balanced`, `Performance`), output byte estimator, native C++ PCM peak extraction, RBJ biquad/dynamics DSP, and RNNoise C99 speech denoising (`-DUSE_WEIGHTS_FILE=1`, 16 KiB ELF alignment).
- **Real-Time Device Resource Monitor (`DeviceResourcePanel`)**: Displays live RAM, app memory, CPU %, thermal status, battery, and storage in Settings and Studio Convert.
- **AI Audio Enhancement Studio & Model Manager (`AiStudioScreen`, `AiAudioService`, `AiModelManager`)**: Offline noise removal, real DSP Voice Styles, A/B Original vs Enhanced preview, before/after waveforms, and consent-based SHA-256-verified downloads (RNNoise, DeepFilterNet3, GTCRN).
- **Voice & Audio Recorder (`VoiceRecorderSheet`, `AudioRecorderService`)**: Native Android `MediaRecorder` channel (`M4A/MP3/WAV`, pause/resume, live meter, mic noise suppression) with automatic `MediaRepository` registration.
- **Categorized Tools Catalogue (`ToolsCatalogueTab`)**: 7 searchable categories with favorites, recently used, I/O badges, and compatibility notices.

### Changed & Fixed
- **Fixed Audio Studio Infinite Loading & Rescan Bugs**: Added `MediaLibraryLoadState` incremental states, `_scanEpoch` cancellation, SQLite-first presentation, `Isolate.run` duplicate hashing, 250 ms debounced listener, and pagination (`60` items/page).
- **Fixed File Deletion Reappearing & Duplicates**: Upgraded SQLite to v5 (`dismissed_assets`), added Android 11+ `MediaStore.createDeleteRequest` + SAF `DocumentFile.delete`, and separated `DeleteScope` (`queueOnly`, `libraryIndexOnly`, `physicalFile`).
- **Fixed Audio Player Navigation**: Converted full player to non-stacking `AudioPlayerScreen.open` modal sheet and upgraded `_MiniAudioBar` with live progress and Stop/Close.
- **Redesigned `StudioConvertTab` & `ToolsSectionScreen`**: Replaced horizontal strip with `Add Files (SAF)`, `From Library` multi-select sheet, `Select All / Remove Selected / Clear Queue`, `VIDEO` vs `AUDIO` badges, and live size estimates.

## [2.0.1+201] — 2026-12-18

### Added
- **Version-Aware Android Storage Access & In-App Media Browser** (`MediaStorageHelper.kt`, `MediaStorageBridge`, `MediaBrowserScreen`, `PermissionGateCard`): Added Android 14+ (`READ_MEDIA_VISUAL_USER_SELECTED`), Android 13 (`READ_MEDIA_VIDEO` + `READ_MEDIA_AUDIO`), and Android <= 12 (`READ_EXTERNAL_STORAGE`) runtime permission handling without `MANAGE_EXTERNAL_STORAGE`, paginated lazy `MediaStore` scanning, folder grouping (`Downloads`, `Camera`, `Screen Recordings`, `Converted`, `Imported`), grid/list layouts, search/sort/filter, multi-select, and persisted SAF document/tree import and export.
- **Centralized `MediaRepository` & Persistent SQLite v4 Library** (`MediaAsset`, `MediaRepository`, `DatabaseService`, `SharedAssetPickerStrip`): Unified all workspaces (**Video**, **Audio**, **Convert**, **Waveform Editor**, **Metadata Editor**, **Video Player**, **Audio Player**) onto a single deduplicated `MediaAsset` identity with strict Video vs Audio separation and persisted selection/subtitle/resume-position state.
- **Automatic FFprobe Media Analysis & Details Screen** (`MediaMetadataService`, `MediaDetailsScreen`): Probes resolution, frame rate, container format, video/audio codecs & bitrates, multi-audio streams, embedded subtitles, and tags/artwork with cached invalidation.
- **Media3 ExoPlayer Video Player** (`NativeVideoPlayerFactory.kt`, `NativeVideoPlayer`, `VideoPlayerScreen`, `SubtitleSyncHelper`): Full native ExoPlayer + `PlayerView` supporting seek timeline, `-10s`/`+10s`, double-tap seeking, `0.25x–2.0x` speeds, Fit/Fill/Original aspect modes, fullscreen + orientation handling, swipe brightness & volume gestures, Picture-in-Picture, playback resume, live multi-audio track switching, and embedded + external SAF `.srt`/`.vtt`/`.ass`/`.ssa` subtitles with live sync offset and styling.
- **5-Tab Navigation & Hierarchical Back Stack** (`MainNavigationShell`, `VideoSectionScreen`, `AudioSectionScreen`, `ToolsSectionScreen`): Reorganized navigation into **Home**, **Video**, **Audio**, **Tools**, and **Library** with `PopScope` Back unwinding through sub-selections, folders, search, section tabs, tab history, and double-back exit confirmation on Home.

### Changed & Fixed
- Upgraded `AudioPlayerScreen` & `AudioPlayerService` with `MediaAsset` queues, `content://` URI playback, seekable waveform scrub bars, volume/mute controls, queue sheet, interruption recovery, and artwork metadata notifications.
- Connected `StudioConvertTab`, `StudioEditorTab` (adding multi-track video audio selection and temporary audio preview extraction), `StudioTagsTab` (adding embedded cover artwork preview and explicit confirmation before overwriting originals), `AudioLibraryService`, and `LibraryScreen` to `MediaRepository`.
- Replaced hardcoded Android `/storage/emulated/0/...` fallback path in `OutputManager` with dynamic external storage resolution and SAF tree export.
- Updated `OnboardingScreen` with privacy-first media permission opt-in and Back navigation across steps, and repaired `ResultScreen` back routing.
- Removed developer name attribution throughout application source, UI, installer scripts, tests, and documentation.

## [2.0.0+200] — 2026-12-18

### Added
- **V2A 2.0 Material 3 Interface**: Multi-tab Android shell + mini audio bar + Light, Dark, **AMOLED Black**, and System themes.
- **Smart Conversion Planner** (`SmartConversionPlanner`): Expanded to 8 formats (**MP3, AAC, M4A, WAV, FLAC, OGG, Opus, AIFF**), explicit method badges (`Fast Stream Copy`, `Lossless Conversion`, `High-Quality Encoding`, `Standard Encoding`), CBR/VBR toggle, and automatic codec/channel/sample-rate safety guards.
- **Waveform Audio Editor** (`WaveformService`, `AudioEditorController`, `AudioEditorExportService`, `WaveformEditorWidget`): Real PCM peak extraction with SHA-256 disk/memory cache, `1x–20x` zoom + pan, draggable ms bounds, multi-region selection, split, seamless merge, fade-in/fade-out envelopes, and 50-step Undo/Redo.
- **Audio Processing Studio** (`AudioProcessingConfig`, `AudioProcessingPanel`): 10-band EQ (`31 Hz–16 kHz` + presets), Bass/Treble shelves, FFT Noise Reduction (`afftdn`), EBU R128 loudness normalization, silence trimming, and custom channel routing.
- **Lossless Metadata & Artwork Editor** (`StudioTagsTab`): Stream-copy ID3/Vorbis/MP4 tag & cover art editing without re-encoding audio.
- **Organized Audio Library & Player** (`AudioLibraryService`, `LibraryScreen`, `audio_service`): Search, sort, format filter, persistent SQLite Playlists & Recently Played history, SHA-256/filename duplicate detection, safe rename, format folder organizer, and lock-screen media controls.
- **Official GitHub Update Checker** (`GitHubUpdateService`, `GitHubUpdateCard`): Strict SemVer 2.0.0 + prerelease comparison against `https://api.github.com/repos/margacis2/v2a/releases/latest`, ABI APK matching, HTTPS download progress, APK ZIP + SHA-256 + Android package/cert continuity checks, and offline/rate-limit handling.
- **Android Platform Integration**: `ConversionForegroundService` (`mediaProcessing` + `dataSync`), Share Sheet / Open-With intent filters (`ACTION_SEND`, `ACTION_SEND_MULTIPLE`, `ACTION_VIEW`), native `StatFs` storage & `PowerManager` thermal telemetry, MediaStore music export, and `FileProvider`.

### Fixed
- Fixed critical bug in `DesktopMediaEngine` parsing FFmpeg `-progress out_time_ms` as milliseconds when FFmpeg emits microseconds.
- Fixed `-b:a 0k` fallback when converting FLAC/custom zero-bitrate jobs into lossy formats.
- Fixed fade-out start offset calculation (`afade=t=out`) on trimmed clips so fade-out triggers at trimmed output end.
- Fixed non-disposed `TextEditingController` and `StreamSubscription` leaks across player, settings, history, and provider classes.
- Fixed parallel write-test filename collision in `OutputManager._isWritable` and upgraded SQLite schema to v3 for job crash recovery.

## [1.2.3] — Earlier
- Instant asynchronous enqueue navigation on desktop, dynamic multichannel downmixing, and FFprobe validation.

## [1.2.2] — Earlier
- Bounded desktop queue execution, SQLite v2 migration, and desktop audio trimmer/player screens.

## [1.2.1] / [1.2.0] / [1.0.0]
- Multi-platform desktop support (Windows, macOS, Linux) and initial Android V2A converter release.
