import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Matches `ResourcePolicy` in `native/v2a_core/src/lib.rs`.
final class _NativeResourcePolicy extends Struct {
  @Int32()
  external int maxConcurrency;

  @Int32()
  external int profileCode;

  @Int32()
  external int ffmpegThreads;

  @Int32()
  external int enableWaveformCache;

  @Int32()
  external int maxThumbnailCache;

  @Int32()
  external int allowParallelAi;
}

/// Matches `V2aDspConfig` in `native/v2a_dsp/v2a_dsp.h`.
final class _NativeDspConfig extends Struct {
  @Int32()
  external int enableRnnoise;

  @Float()
  external double rnnoiseStrength;

  @Float()
  external double highpassHz;

  @Float()
  external double clarityDb;

  @Float()
  external double warmthDb;

  @Float()
  external double gainDb;

  @Float()
  external double compressRatio;

  @Float()
  external double normalizePeakDb;

  @Int32()
  external int trimSilence;

  @Float()
  external double silenceThresholdDb;

  external Pointer<Utf8> weightsPath;
}

typedef _CoreSchedulerCreateNative = Uint64 Function(Int32, Int32);
typedef _CoreSchedulerCreateDart = int Function(int, int);

typedef _CoreSchedulerDestroyNative = Void Function(Uint64);
typedef _CoreSchedulerDestroyDart = void Function(int);

typedef _CoreSchedulerSetLimitsNative = Int32 Function(Uint64, Int32, Int32, Int32);
typedef _CoreSchedulerSetLimitsDart = int Function(int, int, int, int);

typedef _CoreSchedulerEnqueueNative = Int32 Function(Uint64, Pointer<Utf8>, Int32, Uint64);
typedef _CoreSchedulerEnqueueDart = int Function(int, Pointer<Utf8>, int, int);

typedef _CoreSchedulerNextNative = Int32 Function(Uint64, Pointer<Utf8>, Int32);
typedef _CoreSchedulerNextDart = int Function(int, Pointer<Utf8>, int);

typedef _CoreSchedulerMarkNative = Int32 Function(Uint64, Pointer<Utf8>, Int32);
typedef _CoreSchedulerMarkDart = int Function(int, Pointer<Utf8>, int);

typedef _CoreSchedulerSimpleNative = Int32 Function(Uint64);
typedef _CoreSchedulerSimpleDart = int Function(int);

typedef _CoreComputePolicyNative = _NativeResourcePolicy Function(
    Uint64, Uint64, Int32, Int32);
typedef _CoreComputePolicyDart = _NativeResourcePolicy Function(
    int, int, int, int);

typedef _CoreEstimateBytesNative = Uint64 Function(
    Uint64, Uint32, Uint32, Uint32, Int32);
typedef _CoreEstimateBytesDart = int Function(int, int, int, int, int);

typedef _DspVersionNative = Int32 Function();
typedef _DspVersionDart = int Function();

typedef _DspPcmPeaksNative = Int32 Function(
    Pointer<Int16>, Int32, Int32, Pointer<Float>, Int32);
typedef _DspPcmPeaksDart = int Function(
    Pointer<Int16>, int, int, Pointer<Float>, int);

typedef _DspProcessWavNative = Int32 Function(
    Pointer<Utf8>, Pointer<Utf8>, Pointer<_NativeDspConfig>, Pointer<Int32>);
typedef _DspProcessWavDart = int Function(
    Pointer<Utf8>, Pointer<Utf8>, Pointer<_NativeDspConfig>, Pointer<Int32>);

class ResourcePolicyResult {
  final int maxConcurrency;
  /// 0 = LowMemory, 1 = Balanced, 2 = Performance
  final int profileCode;
  final int ffmpegThreads;
  final bool enableWaveformCache;
  final int maxThumbnailCache;
  final bool allowParallelAi;

  const ResourcePolicyResult({
    required this.maxConcurrency,
    required this.profileCode,
    required this.ffmpegThreads,
    required this.enableWaveformCache,
    required this.maxThumbnailCache,
    required this.allowParallelAi,
  });

  String get profileLabel => switch (profileCode) {
        0 => 'Low Memory',
        2 => 'Performance',
        _ => 'Balanced',
      };
}

class NativeDspConfig {
  final bool enableRnnoise;
  final double rnnoiseStrength;
  final double highpassHz;
  final double clarityDb;
  final double warmthDb;
  final double gainDb;
  final double compressRatio;
  final double normalizePeakDb;
  final bool trimSilence;
  final double silenceThresholdDb;
  final String? weightsPath;

  const NativeDspConfig({
    this.enableRnnoise = false,
    this.rnnoiseStrength = 0.85,
    this.highpassHz = 80.0,
    this.clarityDb = 0.0,
    this.warmthDb = 0.0,
    this.gainDb = 0.0,
    this.compressRatio = 1.0,
    this.normalizePeakDb = 0.0,
    this.trimSilence = false,
    this.silenceThresholdDb = -45.0,
    this.weightsPath,
  });
}

/// FFI bridge to Rust (`libv2a_core`) and C/C++ + RNNoise (`libv2a_dsp`).
/// Gracefully falls back when native libraries are unavailable (e.g., host unit tests).
class NativeBridgeFfi {
  static final NativeBridgeFfi _instance = NativeBridgeFfi._internal();
  factory NativeBridgeFfi() => _instance;

  DynamicLibrary? _coreLib;
  DynamicLibrary? _dspLib;

  _CoreSchedulerCreateDart? _schedulerCreate;
  _CoreSchedulerDestroyDart? _schedulerDestroy;
  _CoreSchedulerSetLimitsDart? _schedulerSetLimits;
  _CoreSchedulerEnqueueDart? _schedulerEnqueue;
  _CoreSchedulerNextDart? _schedulerNext;
  _CoreSchedulerMarkDart? _schedulerMark;
  _CoreSchedulerSimpleDart? _schedulerCancelAll;
  _CoreSchedulerSimpleDart? _schedulerPauseAll;
  _CoreSchedulerSimpleDart? _schedulerResumeAll;
  _CoreSchedulerSimpleDart? _schedulerActiveCount;
  _CoreComputePolicyDart? _computePolicy;
  _CoreEstimateBytesDart? _estimateBytes;

  _DspVersionDart? _dspVersion;
  _DspPcmPeaksDart? _dspPcmPeaks;

  NativeBridgeFfi._internal() {
    _tryLoadCore();
    _tryLoadDsp();
  }

  bool get isCoreLoaded => _coreLib != null && _computePolicy != null;
  bool get isDspLoaded => _dspLib != null && _dspPcmPeaks != null;

  void _tryLoadCore() {
    try {
      final libName = Platform.isAndroid
          ? 'libv2a_core.so'
          : Platform.isWindows
              ? 'v2a_core.dll'
              : 'libv2a_core.so';
      final lib = DynamicLibrary.open(libName);
      _schedulerCreate = lib
          .lookupFunction<_CoreSchedulerCreateNative, _CoreSchedulerCreateDart>(
              'v2a_scheduler_create');
      _schedulerDestroy = lib
          .lookupFunction<_CoreSchedulerDestroyNative, _CoreSchedulerDestroyDart>(
              'v2a_scheduler_destroy');
      _schedulerSetLimits = lib.lookupFunction<_CoreSchedulerSetLimitsNative,
          _CoreSchedulerSetLimitsDart>('v2a_scheduler_set_limits');
      _schedulerEnqueue = lib
          .lookupFunction<_CoreSchedulerEnqueueNative, _CoreSchedulerEnqueueDart>(
              'v2a_scheduler_enqueue');
      _schedulerNext = lib
          .lookupFunction<_CoreSchedulerNextNative, _CoreSchedulerNextDart>(
              'v2a_scheduler_next_runnable');
      _schedulerMark = lib
          .lookupFunction<_CoreSchedulerMarkNative, _CoreSchedulerMarkDart>(
              'v2a_scheduler_mark_state');
      _schedulerCancelAll = lib
          .lookupFunction<_CoreSchedulerSimpleNative, _CoreSchedulerSimpleDart>(
              'v2a_scheduler_cancel_all');
      _schedulerPauseAll = lib
          .lookupFunction<_CoreSchedulerSimpleNative, _CoreSchedulerSimpleDart>(
              'v2a_scheduler_pause_all');
      _schedulerResumeAll = lib
          .lookupFunction<_CoreSchedulerSimpleNative, _CoreSchedulerSimpleDart>(
              'v2a_scheduler_resume_all');
      _schedulerActiveCount = lib
          .lookupFunction<_CoreSchedulerSimpleNative, _CoreSchedulerSimpleDart>(
              'v2a_scheduler_active_count');
      _computePolicy = lib
          .lookupFunction<_CoreComputePolicyNative, _CoreComputePolicyDart>(
              'v2a_compute_resource_policy');
      _estimateBytes = lib
          .lookupFunction<_CoreEstimateBytesNative, _CoreEstimateBytesDart>(
              'v2a_estimate_output_bytes');
      _coreLib = lib;
    } catch (_) {
      _coreLib = null;
    }
  }

  void _tryLoadDsp() {
    try {
      final libName = Platform.isAndroid
          ? 'libv2a_dsp.so'
          : Platform.isWindows
              ? 'v2a_dsp.dll'
              : 'libv2a_dsp.so';
      final lib = DynamicLibrary.open(libName);
      _dspVersion =
          lib.lookupFunction<_DspVersionNative, _DspVersionDart>('v2a_dsp_version');
      _dspPcmPeaks = lib.lookupFunction<_DspPcmPeaksNative, _DspPcmPeaksDart>(
          'v2a_pcm_peaks_i16');
      _dspLib = lib;
    } catch (_) {
      _dspLib = null;
    }
  }

  int get dspVersion => _dspVersion?.call() ?? 0;

  ResourcePolicyResult computeResourcePolicy({
    required int totalRamMb,
    required int availRamMb,
    required int thermalCode,
    required int requestedProfile,
  }) {
    if (_computePolicy != null) {
      final r = _computePolicy!(
        totalRamMb < 0 ? 0 : totalRamMb,
        availRamMb < 0 ? 0 : availRamMb,
        thermalCode,
        requestedProfile,
      );
      return ResourcePolicyResult(
        maxConcurrency: r.maxConcurrency,
        profileCode: r.profileCode,
        ffmpegThreads: r.ffmpegThreads,
        enableWaveformCache: r.enableWaveformCache != 0,
        maxThumbnailCache: r.maxThumbnailCache,
        allowParallelAi: r.allowParallelAi != 0,
      );
    }

    // Exact fallback matching native/v2a_core/src/lib.rs
    int profile;
    if (requestedProfile >= 0 && requestedProfile <= 2) {
      profile = requestedProfile;
    } else if (totalRamMb <= 4500 || availRamMb <= 1400 || thermalCode >= 2) {
      profile = 0;
    } else if (totalRamMb >= 9500 && availRamMb >= 3500 && thermalCode == 0) {
      profile = 2;
    } else {
      profile = 1;
    }
    if (thermalCode >= 3 || (availRamMb > 0 && availRamMb < 900)) {
      profile = 0;
    }

    return switch (profile) {
      0 => const ResourcePolicyResult(
          maxConcurrency: 1,
          profileCode: 0,
          ffmpegThreads: 2,
          enableWaveformCache: false,
          maxThumbnailCache: 64,
          allowParallelAi: false,
        ),
      2 => const ResourcePolicyResult(
          maxConcurrency: 3,
          profileCode: 2,
          ffmpegThreads: 4,
          enableWaveformCache: true,
          maxThumbnailCache: 400,
          allowParallelAi: false,
        ),
      _ => ResourcePolicyResult(
          maxConcurrency: thermalCode >= 1 ? 1 : 2,
          profileCode: 1,
          ffmpegThreads: 3,
          enableWaveformCache: true,
          maxThumbnailCache: 180,
          allowParallelAi: false,
        ),
    };
  }

  /// Maps format extension (mp3, aac, m4a, opus, ogg, wav, flac, aiff) to native format code.
  static int formatCodeForExtension(String ext) {
    return switch (ext.toLowerCase()) {
      'mp3' => 0,
      'aac' => 1,
      'm4a' => 2,
      'opus' => 3,
      'ogg' => 4,
      'wav' => 5,
      'flac' => 6,
      'aiff' => 7,
      _ => 0,
    };
  }

  /// Format codes: 0=mp3, 1=aac, 2=m4a, 3=opus, 4=ogg, 5=wav, 6=flac, 7=aiff
  int estimateOutputBytes({
    required int durationMs,
    required int bitrateKbps,
    required int sampleRate,
    required int channels,
    required int formatCode,
  }) {
    if (_estimateBytes != null) {
      return _estimateBytes!(
        durationMs < 0 ? 0 : durationMs,
        bitrateKbps < 0 ? 0 : bitrateKbps,
        sampleRate < 0 ? 0 : sampleRate,
        channels < 0 ? 0 : channels,
        formatCode,
      );
    }
    if (durationMs <= 0) return 0;
    final secs = durationMs / 1000.0;
    final ch = channels == 0 ? 2 : channels;
    final sr = sampleRate == 0 ? 44100 : sampleRate;
    if (formatCode == 5 || formatCode == 7) {
      return (secs * sr * ch * 2.0 + 44.0).round();
    }
    if (formatCode == 6) {
      return (secs * sr * ch * 2.0 * 0.58).round();
    }
    final kbps = bitrateKbps == 0 ? 192 : bitrateKbps;
    return ((secs * kbps * 1000.0 / 8.0) + 4096.0).round();
  }

  int createScheduler({int maxConcurrency = 2, int profileCode = 1}) {
    return _schedulerCreate?.call(maxConcurrency, profileCode) ?? 0;
  }

  void destroyScheduler(int handle) {
    if (handle != 0) _schedulerDestroy?.call(handle);
  }

  void setSchedulerLimits(
    int handle, {
    required int maxConcurrency,
    required int profileCode,
    required int thermalLevel,
  }) {
    if (handle != 0) {
      _schedulerSetLimits?.call(handle, maxConcurrency, profileCode, thermalLevel);
    }
  }

  void enqueueSchedulerJob(int handle, String jobId, int priority, int sizeBytes) {
    if (handle == 0 || _schedulerEnqueue == null) return;
    final ptr = jobId.toNativeUtf8();
    try {
      _schedulerEnqueue!(handle, ptr, priority, sizeBytes < 0 ? 0 : sizeBytes);
    } finally {
      calloc.free(ptr);
    }
  }

  String? nextRunnableJob(int handle) {
    if (handle == 0 || _schedulerNext == null) return null;
    final buf = calloc<Uint8>(128);
    try {
      final len = _schedulerNext!(handle, buf.cast<Utf8>(), 128);
      if (len <= 0) return null;
      return buf.cast<Utf8>().toDartString(length: len);
    } finally {
      calloc.free(buf);
    }
  }

  void markSchedulerJobState(int handle, String jobId, int stateCode) {
    if (handle == 0 || _schedulerMark == null) return;
    final ptr = jobId.toNativeUtf8();
    try {
      _schedulerMark!(handle, ptr, stateCode);
    } finally {
      calloc.free(ptr);
    }
  }

  void cancelAllScheduler(int handle) {
    if (handle != 0) _schedulerCancelAll?.call(handle);
  }

  void pauseAllScheduler(int handle) {
    if (handle != 0) _schedulerPauseAll?.call(handle);
  }

  void resumeAllScheduler(int handle) {
    if (handle != 0) _schedulerResumeAll?.call(handle);
  }

  int activeSchedulerCount(int handle) {
    if (handle == 0 || _schedulerActiveCount == null) return 0;
    return _schedulerActiveCount!(handle);
  }

  /// Fast C++ PCM int16 peak extraction. Returns null if native DSP is unavailable.
  List<double>? extractPcmPeaksI16(
    Uint8List pcmBytes, {
    int channels = 1,
    int targetBins = 600,
  }) {
    if (_dspPcmPeaks == null || pcmBytes.length < 2 || targetBins <= 0) {
      return null;
    }
    final sampleCount = pcmBytes.length ~/ 2;
    final inPtr = calloc<Int16>(sampleCount);
    final outPtr = calloc<Float>(targetBins);
    try {
      final inView = inPtr.asTypedList(sampleCount);
      final bd = ByteData.sublistView(pcmBytes);
      for (int i = 0; i < sampleCount; i++) {
        inView[i] = bd.getInt16(i * 2, Endian.little);
      }
      final written = _dspPcmPeaks!(inPtr, sampleCount, channels, outPtr, targetBins);
      if (written <= 0) return null;
      final outView = outPtr.asTypedList(written);
      return List<double>.generate(
        written,
        (i) => outView[i].clamp(0.02, 1.0).toDouble(),
      );
    } finally {
      calloc.free(inPtr);
      calloc.free(outPtr);
    }
  }

  /// Runs C++/RNNoise DSP pipeline on a 16-bit PCM WAV file in a background isolate.
  /// Returns 0 on success, -10/-11 if RNNoise weights are missing/invalid, -99 on cancel.
  Future<int> processWavNative({
    required String inWavPath,
    required String outWavPath,
    required NativeDspConfig config,
  }) async {
    return Isolate.run(() {
      final libName = Platform.isAndroid
          ? 'libv2a_dsp.so'
          : Platform.isWindows
              ? 'v2a_dsp.dll'
              : 'libv2a_dsp.so';
      final DynamicLibrary lib;
      try {
        lib = DynamicLibrary.open(libName);
      } catch (_) {
        return -100;
      }
      final proc = lib.lookupFunction<_DspProcessWavNative, _DspProcessWavDart>(
        'v2a_dsp_process_wav',
      );

      final inPtr = inWavPath.toNativeUtf8();
      final outPtr = outWavPath.toNativeUtf8();
      final weightsPtr = (config.weightsPath != null && config.weightsPath!.isNotEmpty)
          ? config.weightsPath!.toNativeUtf8()
          : nullptr;
      final cfgPtr = calloc<_NativeDspConfig>();
      final cancelPtr = calloc<Int32>();
      try {
        cancelPtr.value = 0;
        cfgPtr.ref
          ..enableRnnoise = config.enableRnnoise ? 1 : 0
          ..rnnoiseStrength = config.rnnoiseStrength
          ..highpassHz = config.highpassHz
          ..clarityDb = config.clarityDb
          ..warmthDb = config.warmthDb
          ..gainDb = config.gainDb
          ..compressRatio = config.compressRatio
          ..normalizePeakDb = config.normalizePeakDb
          ..trimSilence = config.trimSilence ? 1 : 0
          ..silenceThresholdDb = config.silenceThresholdDb
          ..weightsPath = weightsPtr;

        return proc(inPtr, outPtr, cfgPtr, cancelPtr);
      } finally {
        calloc.free(inPtr);
        calloc.free(outPtr);
        if (weightsPtr != nullptr) calloc.free(weightsPtr);
        calloc.free(cfgPtr);
        calloc.free(cancelPtr);
      }
    });
  }
}
