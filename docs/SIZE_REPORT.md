# V2A 1.4.0 — APK Size Report (Phase 1)

**Branch:** `feat/1.4.0` · **Baseline (`1.3.0+2400`)**:

| Artifact | Baseline (`1.3.0+2400`) | Size (MB) |
|---|---|---|
| `app-arm64-v8a-release.apk` | `67,000,064` B | `63.90 MB` |
| `app-armeabi-v7a-release.apk` | `102,741,812` B | `97.98 MB` |
| `app-x86_64-release.apk` | `74,978,835` B | `71.51 MB` |

## Package Evaluation
- `ffmpeg_kit_flutter_new_audio`: **Not published on pub.dev** (returned no version from `https://pub.dev/api/packages/ffmpeg_kit_flutter_new_audio`).
- `ffmpeg_kit_flutter_new_min` (`5.0.0`): Available, but excludes external GPL encoders (such as `libmp3lame` / `libvorbis` / `libopus`) required by V2A's MP3, OGG, and Opus presets.
- **Decision**: Keep `ffmpeg_kit_flutter_new` (`full-gpl`) so every output format, preset, stream-copy, trim, waveform, and FFprobe call continues working identically. Apply safe Android build optimizations (`--split-debug-info --obfuscate`, R8 minify & `shrinkResources`).

## FFmpeg 9 Audit
- Checked `lib/` for deprecated options (`-vsync`, `-map_channel`, `-psnr`, `-top`, `-absf`, `-vbsf`, `-filter_script`, `-qphist`, `-adrift_threshold`).

## Final (`1.4.0+2500` with `--obfuscate --split-debug-info`)

| Artifact | Baseline (`1.3.0`) | Final (`1.4.0`) | Delta | `zipalign` | `apksigner` | SHA-256 |
|---|---|---|---|---|---|---|
| `app-arm64-v8a-release.apk` | `67,000,064` B (63.90 MB) | **`65,755,020` B (62.71 MB)** | **`-1.19 MB`** | `0` | `0` | `27766c0a15270fd125e8e8021885bbb324f2a177088f2576a6b34416746880a1` |
| `app-armeabi-v7a-release.apk` | `102,741,812` B (97.98 MB) | **`101,267,388` B (96.58 MB)** | **`-1.40 MB`** | `0` | `0` | `b3890942b8ba6522e3d66af76a3e16bdabf82d56fb132688c1819d1d2c99add1` |
| `app-x86_64-release.apk` | `74,978,835` B (71.51 MB) | **`73,733,791` B (70.32 MB)** | **`-1.19 MB`** | `0` | `0` | `1a3f56f46cb6d9c4210bd666130544c898ad46b9ee5d0d557132d5ea7081ba7f` |
