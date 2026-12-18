# Changelog

All notable changes to **V2A — Audio Conversion Studio** are documented in this file.

## [2.0.0+200] — 2026-12-18

### Added
- **V2A 2.0 Material 3 Interface**: 4-tab Android `MainNavigationShell` (Home, Studio, Queue, Library) + mini audio bar + Light, Dark, **AMOLED Black**, and System themes.
- **Smart Conversion Planner** (`SmartConversionPlanner`): Expanded to 8 formats (**MP3, AAC, M4A, WAV, FLAC, OGG, Opus, AIFF**), explicit method badges (`Fast Stream Copy`, `Lossless Conversion`, `High-Quality Encoding`, `Standard Encoding`), CBR/VBR toggle, and automatic codec/channel/sample-rate safety guards.
- **Waveform Audio Editor** (`WaveformService`, `AudioEditorController`, `AudioEditorExportService`, `WaveformEditorWidget`): Real PCM peak extraction with SHA-256 disk/memory cache, `1x–20x` zoom + pan, draggable ms bounds, multi-region selection, split, seamless merge, fade-in/fade-out envelopes, and 50-step Undo/Redo.
- **Audio Processing Studio** (`AudioProcessingConfig`, `AudioProcessingPanel`): 10-band EQ (`31 Hz–16 kHz` + presets), Bass/Treble shelves, FFT Noise Reduction (`afftdn`), EBU R128 loudness normalization, silence trimming, and custom channel routing.
- **Lossless Metadata & Artwork Editor** (`StudioTagsTab`): Stream-copy ID3/Vorbis/MP4 tag & cover art editing without re-encoding audio.
- **Organized Audio Library & Player** (`AudioLibraryService`, `LibraryScreen`, `audio_service`): Search, sort, format filter, persistent SQLite Playlists & Recently Played history, SHA-256/filename duplicate detection, safe rename, format folder organizer, and lock-screen media controls.
- **Official GitHub Update Checker** (`GitHubUpdateService`, `GitHubUpdateCard`): Strict SemVer 2.0.0 + prerelease comparison against `https://api.github.com/repos/margacis2/v2a/releases/latest`, ABI APK matching, HTTPS download progress, APK ZIP + SHA-256 + Android package/cert continuity checks, offline/rate-limit handling, and "About V2A" crediting **TAMILSELVAN**.
- **Android Platform Integration**: `ConversionForegroundService` (`mediaProcessing` + `dataSync`), Share Sheet / Open-With intent filters (`ACTION_SEND`, `ACTION_SEND_MULTIPLE`, `ACTION_VIEW`), native `StatFs` storage & `PowerManager` thermal telemetry, MediaStore music export, and `FileProvider`.

### Fixed
- Fixed critical bug in `DesktopMediaEngine` parsing FFmpeg `-progress out_time_ms` as milliseconds when FFmpeg emits microseconds (eliminates premature 99% progress jumps).
- Fixed `-b:a 0k` fallback when converting FLAC/custom zero-bitrate jobs into lossy formats.
- Fixed fade-out start offset calculation (`afade=t=out`) on trimmed clips so fade-out triggers at the end of the trimmed output rather than source end.
- Fixed non-disposed `TextEditingController` and `StreamSubscription` leaks across player, settings, history, and provider classes.
- Fixed `AppStateProvider` performance monitor stream subscription cleanup.
- Fixed `_selectedTrackIndex` mismatch with `audioStreamIndex` in multi-track conversion settings.
- Fixed `' kHz'` blank label bug on custom sample rates in mobile settings UI.
- Fixed parallel write-test filename collision in `OutputManager._isWritable` causing flaky failures in concurrent batch enqueues.
- Replaced hardcoded fake `128 GB` storage fallback and `Random()` fake visualizer bars with real OS storage queries and decoded PCM waveform data.
- Upgraded SQLite schema to v3 to persist DSP config, processing method, diagnostics log, playlists, and playback history, plus recover all 6 in-flight active/cancelling job states safely to `interrupted` after crash/restart.

## [1.2.3] — Earlier
- Instant asynchronous enqueue navigation on desktop, dynamic multichannel downmixing, and FFprobe validation.

## [1.2.2] — Earlier
- Bounded desktop queue execution, SQLite v2 migration, and desktop audio trimmer/player screens.

## [1.2.1] / [1.2.0] / [1.0.0]
- Multi-platform desktop support (Windows, macOS, Linux) and initial Android V2A converter release.
