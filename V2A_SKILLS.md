# V2A Development Skills — V2A 2.0.2 Preparation

**Repository:** `https://github.com/margacis2/v2a`  
**Coding Agent:** Antigravity (project-level installation in `.agents/skills/`, lockfile in `skills-lock.json`)  
**Tooling Verified:** Node.js `v24.19.0`, npm `11.17.0`, `skills` CLI `1.11.0`  
**Total Installed Project Skills:** `10` (target range: `8–10`)

---

## 1. Repository Technology Stack Identified

- **Frontend / Cross-Platform UI:** Flutter & Dart (`pubspec.yaml`: `provider`, `sqflite` / `sqflite_common_ffi`, `just_audio`, `audio_service`, `audio_session`, `file_picker`, `path_provider`, `share_plus`, `open_filex`, `http`, `crypto`).
- **Android Native Layer:** Kotlin (`MainActivity.kt`, `MediaStorageHelper.kt`, `NativeVideoPlayerFactory.kt`, `ConversionForegroundService.kt`), Android Media3 (`media3-exoplayer:1.9.2`, `media3-ui:1.9.2`, `media3-common:1.9.2`), `MediaStore` + Storage Access Framework (`DocumentFile`).
- **Media Processing & Inspection:** `ffmpeg_kit_flutter_new` (FFmpeg/FFprobe on Android) and external `ffmpeg`/`ffprobe` process execution on Desktop.
- **V2A 2.0.2 Roadmap Focus Areas:** Rust/C++ native performance & FFI/JNI/NDK bridges (`16 KiB` page alignment), real-time Audio DSP & noise reduction, Android Perfetto memory/CPU profiling, and mobile ONNX Runtime inference (`NNAPI`/`QNN`).

---

## 2. Installed Project-Level Skills (`10`)

| # | Skill Name | Source Repository | License | Category | Contribution & Selection Rationale |
|---|---|---|---|---|---|
| 1 | `flutter-apply-architecture-best-practices` | `flutter/agent-plugins` | Official Flutter Repo | Flutter & Dart architecture | Enforces clean MVVM + Repository + Service separation matching V2A's `MediaRepository`, `DatabaseService`, and section UI wrappers (`50.9K` installs). |
| 2 | `flutter-add-integration-test` | `flutter/agent-plugins` | Official Flutter Repo | Flutter testing & integration testing | Guides end-to-end Flutter integration tests (`integration_test/device_e2e_test.dart`) and real device workflow automation (`44.9K` installs). |
| 3 | `android-kotlin-core` | `krutikJain/android-agent-skills` | `MIT` | Android Kotlin development | Enforces safe Kotlin nullability, sealed types, data classes, extension functions, and collection pipelines tailored for V2A's Kotlin native bridges without imposing Jetpack Compose/Hilt boilerplate. |
| 4 | `media-playback-footguns` | `maxrave-dev/kotlin-footguns` | `GPL-3.0` | Android MediaStore, SAF & media playback | Prevents real-world Android/Media3 audio focus, queue/shuffle, position restore, fade, and foreground service lifecycle bugs alongside MediaStore/SAF storage boundaries. |
| 5 | `ffmpeg-essentials` | `iamaanahmad/agents-video-editing-skills` | `MIT` | FFmpeg and FFprobe | Provides concise, accurate FFmpeg and FFprobe recipes for stream probing, lossless extraction, trimming, fading, and audio/video synchronization without overwriting inputs. |
| 6 | `rust-jni` | `po4yka/rust-skills` | `BSD-3-Clause` | Rust performance and FFI | Covers safe JVM/Kotlin ↔ Rust JNI bindings (`jni` crate, `AttachCurrentThread`/`DetachCurrentThread`, `GlobalRef`, `RegisterNatives`, panic safety, `UnsatisfiedLinkError` triage). |
| 7 | `rust-android-build` | `po4yka/rust-skills` | `BSD-3-Clause` | C/C++ and Android NDK | Covers Android NDK r30 linker setup, per-ABI `rustflags`, Google Play 16 KiB ELF/ZIP alignment checks (`llvm-readelf`, `zipalign -c -P 16`), `.so` size budgets, and Gradle `jniLibs` integration. |
| 8 | `dsp` | `shortwavlabs/agent-skills` | Community | Audio DSP and noise reduction | Covers real-time C/C++ audio DSP algorithms (biquad/SVF/FIR filters, FFT spectral analysis, dynamics/limiters, interpolation, denormal prevention, fixed-point & embedded resource budgets). |
| 9 | `android-profiler` | `android/skills` | `Apache-2.0` | Android memory and performance profiling | Official Google skill for Perfetto trace recording/analysis, CPU call stacks, Java/native heap & LMK/OOM debugging, Binder storms, and battery/wakelock profiling (`2.5K` installs). |
| 10 | `onnxruntime` | `jstzwj/ai-infra-plugins` | Community | ONNX Runtime and mobile AI inference | Comprehensive reference for ONNX Runtime C/C++ & Rust APIs, mobile Execution Providers (`NNAPI`, `QNN`, `CoreML`), quantization, IO Binding, CMake builds, and profiling. |

---

## 3. Rejected & Pruned Candidates

### Rejected During Inspection & Security Audit
- **`aeondave/malskill@android-jni-ndk` — REJECTED (Security):** GitHub tree inspection showed the repository hosts offensive security / malware tooling (`offensive-tools/windows/mimikatz`, `lazagne`, `rubeus`, `aircrack-ng`, etc.). Excluded completely.
- **`microsoft/onnxruntime@ort-build` — REJECTED (Scope Mismatch):** `SKILL.md` specifically targets building the ONNX Runtime repository itself from source (`./build.sh` / `build.bat`), not embedding ONNX Runtime inference into a mobile app.
- **`davidcastagnetoa/skills@onnx_runtime` — REJECTED (Scope Mismatch):** `SKILL.md` targets Python server KYC facial recognition (`ArcFace`, `pip install onnxruntime-gpu`), unrelated to mobile audio inference.
- **`alinaqi/maggy@android-kotlin` — REJECTED (Stack Mismatch):** Assumes full Jetpack Compose + Hilt + Room architecture, whereas V2A's Android UI is Flutter with focused Kotlin platform bridges and `sqflite`.
- **`mohitmishra786/low-level-dev-skills@rust-ffi` — REJECTED (Not Found / Collection Overlap):** `skills/rust-ffi/SKILL.md` path was unavailable on `main`, and `po4yka/rust-skills` (`rust-jni` + `rust-android-build`) provides targeted BSD-3-Clause Android JNI/NDK coverage.
- **Unrelated Web/Backend/Cross-Platform Framework Skills:** Skipped `react-native`, `ionic`, `capacitor`, `threejs`, `cuda`, `pytorch`, and server/web framework skills surfaced in partial search matches.

### Pruned Previous Micro-Skills (To Stay Within 8–10 Non-Overlapping Skills)
The following older V2A 2.0.1 project skills were removed via `npx skills remove` to keep the active project set concise (`10` total) and avoid overlapping micro-skills:
- `dart-add-unit-test`, `dart-use-path-package`, `flutter-add-widget-test`, `flutter-fix-layout-issues` (`flutter/agent-plugins`) — consolidated around `flutter-apply-architecture-best-practices` and `flutter-add-integration-test`.
- `media3-audio-playback`, `media3-background-playback-service`, `media3-inspector-metadata-thumbnails`, `media3-lifecycle-state`, `media3-video-playback`, `media3-view-ui-player` (`sunnat629/android-media-pack`) — V2A 2.0.1 Media3 integration is already implemented, and `media-playback-footguns` covers ongoing Media3 playback/service pitfalls cleanly.

---

## 4. Security & Integrity Audit Notes

- All 8 newly added `SKILL.md` files were fetched and inspected before installation: zero credential prompts, zero destructive shell commands (`rm -rf`, piped shell downloads), and zero secret-exfiltration patterns.
- All 8 newly installed skills passed the `skills` CLI built-in security checks (`Gen: Safe`, `Socket: 0 alerts`, `Snyk: Low Risk`).
- Application source code (`lib/`, `android/`, `test/`) was **not modified** during this task.

---

## 5. Verification (`npx skills list`)

Verified with `npx.cmd skills list` in `C:\Users\margacis\Downloads\v2a` (all `10` skills linked under `~\Downloads\v2a\.agents\skills\` for `Antigravity`, recorded in `skills-lock.json` v2):

- `android-kotlin-core` (`krutikJain/android-agent-skills`)
- `android-profiler` (`android/skills`)
- `dsp` (`shortwavlabs/agent-skills`)
- `ffmpeg-essentials` (`iamaanahmad/agents-video-editing-skills`)
- `flutter-add-integration-test` (`flutter/agent-plugins`)
- `flutter-apply-architecture-best-practices` (`flutter/agent-plugins`)
- `media-playback-footguns` (`maxrave-dev/kotlin-footguns`)
- `onnxruntime` (`jstzwj/ai-infra-plugins`)
- `rust-android-build` (`po4yka/rust-skills`)
- `rust-jni` (`po4yka/rust-skills`)
