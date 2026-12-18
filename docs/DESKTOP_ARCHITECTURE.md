# V2A 2.0.0 Architecture Specification (Android & Desktop)

## 1. Executive Summary

**V2A 2.0.0 (`2.0.0+200`)** unifies Android (`com.v2a.converter.v2a`) and native 64-bit Desktop (`com.v2a.converter.desktop`) around a shared Material 3 theme architecture, Smart Conversion Planner, authentic waveform editor, SQLite v3 persistence, audio library, and official GitHub release update checker.

- **Android Engine**: `ffmpeg_kit_flutter_new` (`full-gpl`) paired with `ConversionForegroundService`, Share/View intent handling, `StatFs`/thermal telemetry, and `audio_service` lock-screen playback.
- **Desktop Engine**: Native CLI `Process.start` streaming (`ffmpeg` / `ffprobe`) with `-progress pipe:1`, POSIX signal pause/resume, and real disk capacity queries.

---

## 3. Layered Architectural Design

```mermaid
flowchart TD
    subgraph UI ["User Interface Layer"]
        PlatformRouter{"Platform Dispatcher<br/>Platform.isAndroid vs Desktop"}
        PlatformRouter -->|Android| MobileUI["Android Mobile UI<br/>(Existing Screens & Nav)"]
        PlatformRouter -->|Windows / macOS| DesktopShell["Desktop App Shell<br/>(Sidebar, TitleBar, Shortcuts)"]
        DesktopShell --> Tab1["Home Dashboard"]
        DesktopShell --> Tab2["Convert Studio"]
        DesktopShell --> Tab3["Queue Manager"]
        DesktopShell --> Tab4["Audio Trimmer"]
        DesktopShell --> Tab5["Audio Player"]
        DesktopShell --> Tab6["Conversion History"]
        DesktopShell --> Tab7["Settings & Diagnostics"]
        DesktopShell --> Tab8["About V2A"]
    end

    subgraph ServiceLayer ["Unified Service & Domain Layer"]
        JobQueue["Job Queue Service"]
        OutputMgr["Output Manager<br/>(Never Overwrite Collisions)"]
        HistoryDB["Database Service<br/>(sqflite / sqflite_common_ffi)"]
        SettingsSvc["Settings & Preferences"]
    end

    subgraph EngineLayer ["Media Processing Abstraction (MediaEngine)"]
        MediaInterface["MediaEngine Interface"]
        MediaInterface -->|Android| AndroidEngine["AndroidMediaEngine<br/>(FFmpegKit Flutter Plugin)"]
        MediaInterface -->|Windows| WindowsEngine["WindowsMediaEngine<br/>(Process.start: ffmpeg.exe & ffprobe.exe)"]
        MediaInterface -->|macOS| MacOSEngine["MacOSMediaEngine<br/>(Process.start: ffmpeg & ffprobe)"]
    end

    DesktopShell --> ServiceLayer
    MobileUI --> ServiceLayer
    ServiceLayer --> MediaInterface
```

---

## 4. Common Media Engine Interface (`MediaEngine`)

A unified contract abstracts all low-level audio extraction, conversion, trimming, and inspection across platforms:

```dart
abstract class MediaEngine {
  /// Initializes the media engine and locates runtime binaries
  Future<bool> initialize();

  /// Gets the version information of the underlying FFmpeg engine
  Future<String> getVersion();

  /// Probes media file metadata (duration, streams, codecs, sample rate, channels)
  Future<MediaProbeResult> inspectMedia(String filePath);

  /// Executes video-to-audio extraction or audio-to-audio transcoding
  Future<ConversionResult> convertAudio({
    required ConversionJob job,
    required ProgressCallback onProgress,
  });

  /// Trims audio using precise millisecond boundaries
  Future<ConversionResult> trimAudio({
    required String inputPath,
    required String outputPath,
    required int startMs,
    required int endMs,
    ProgressCallback? onProgress,
  });

  /// Cancels an active conversion job
  Future<void> cancelJob(String jobId);

  /// Releases resources
  Future<void> dispose();
}
```

### Desktop Process Engine Details
On Windows and macOS, the engine launches desktop executables via `dart:io` `Process.start`:
- **Progress Monitoring**: Standardized arguments `-progress pipe:1 -nostats` emit key-value progress lines (`out_time_ms=...`, `speed=...`, `total_size=...`) over stdout.
- **Safety**: Command arguments are passed as structured `List<String>` to prevent shell injection, quoting glitches, and path truncation.
- **Streaming**: FFmpeg pipes data without loading multi-gigabyte media files into system RAM.

---

## 5. Desktop UI & Navigation Specification

The Desktop UI adopts native desktop ergonomics with an 8-item sidebar:

| Section | Key Functionality |
|---|---|
| **1. Home** | Quick-start welcome, drag-and-drop media drop zone, system storage stats, FFmpeg readiness banner, instant preset chips. |
| **2. Convert** | Single-file and batch media conversion studio with full preset dropdown (all 8 presets), custom bitrate (16–320 kbps), sample rates, channel modes, volume boost, and EBU R128 loudness normalization. |
| **3. Conversion Queue** | Multi-file background conversion queue with per-job and overall progress, pause/resume, cancel, and auto-recovery. |
| **4. Audio Trimmer** | High-precision waveform visualizer, ±1s, ±5s, ±1m nudge chips, interactive start/end markers, and non-destructive export. |
| **5. Audio Player** | Full offline player supporting MP3, AAC, M4A, WAV, FLAC, OGG, and Opus with playlist queuing, shuffle, repeat, and speed controls (0.5× – 2.0×). |
| **6. Conversion History** | Persistent SQLite conversion records, play output, reveal in File Explorer/Finder, and reconvert actions. |
| **7. Settings** | Default output folder, default preset, audio concurrency, theme toggle (System, Light, Dark), and FFmpeg/FFprobe binary location configuration. |
| **8. About V2A** | Version metadata (v1.2.0 Desktop), system diagnostics, open-source license, and third-party attribution. |

---

## 6. Distribution & Packaging Pipeline

### Windows Packages
1. **EXE Installer** (`V2A-Setup-1.2.0-x64.exe`): Generated via Inno Setup with install wizard, start menu shortcuts, uninstaller, and icon.
2. **MSI Installer** (`V2A-1.2.0-x64.msi`): Standard Windows Installer package for enterprise deployment.
3. **MSIX Package** (`V2A-1.2.0-x64.msix`): Windows 10/11 modern app package with manifest and identity.
4. **Portable ZIP** (`V2A-1.2.0-Portable.zip`): Standalone zero-install archive.

### macOS Packages
1. **App Bundle** (`V2A.app`): Complete signed `.app` bundle with `Info.plist` and icns icon.
2. **DMG Installer** (`V2A-1.2.0-macOS.dmg`): Drag-and-drop installer layout into `/Applications`.
3. **PKG Installer** (`V2A-1.2.0-macOS.pkg`): macOS system installer package.

### Lite vs Complete Modes
- **V2A Lite**: Small download (~15-25 MB). Uses system-installed FFmpeg or prompts user to select `ffmpeg.exe` / `ffmpeg`.
- **V2A Complete**: Standalone download with bundled FFmpeg/FFprobe binaries for instant out-of-the-box offline conversion.

