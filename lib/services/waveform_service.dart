import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'desktop_media_engine.dart';
import 'media_metadata_service.dart';
import 'native_bridge_ffi.dart';

class WaveformExtractionResult {
  final List<double> peaks;
  final bool isAuthentic;
  final String? errorMessage;

  const WaveformExtractionResult({
    required this.peaks,
    required this.isAuthentic,
    this.errorMessage,
  });

  bool get hasPeaks => isAuthentic && peaks.isNotEmpty;
}

class WaveformService {
  static final WaveformService _instance = WaveformService._internal();
  factory WaveformService() => _instance;
  WaveformService._internal();

  final Map<String, List<double>> _memoryCache = {};

  Future<Directory> _getCacheDir() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final dir = Directory(p.join(tempDir.path, 'v2a_waveforms'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      final dir = Directory(p.join(Directory.systemTemp.path, 'v2a_waveforms'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
  }

  Future<String> _cacheKey(
    String filePath,
    int targetSampleCount, {
    int? sizeHint,
    int? modifiedMsHint,
    int audioStreamIndex = 0,
  }) async {
    if (filePath.startsWith('content://')) {
      final raw =
          '$filePath|${sizeHint ?? 0}|${modifiedMsHint ?? 0}|a:$audioStreamIndex|$targetSampleCount';
      return sha256.convert(utf8.encode(raw)).toString();
    }
    final file = File(filePath);
    final stat = await file.stat();
    final raw =
        '$filePath|${stat.size}|${stat.modified.millisecondsSinceEpoch}|a:$audioStreamIndex|$targetSampleCount';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  /// Extracts genuine downsampled PCM waveform peaks using streaming I/O and disk caching.
  /// Supports both filesystem paths and Android `content://` URIs.
  /// Never fabricates decorative pseudo-waveforms on failure.
  Future<WaveformExtractionResult> extractWaveform(
    String audioPath, {
    int targetSampleCount = 600,
    int? sizeHint,
    int? modifiedMsHint,
    int audioStreamIndex = 0,
  }) async {
    final isContentUri = audioPath.startsWith('content://');
    if (!isContentUri) {
      final file = File(audioPath);
      if (!await file.exists()) {
        return const WaveformExtractionResult(
          peaks: [],
          isAuthentic: false,
          errorMessage: 'Audio file does not exist',
        );
      }
    }

    final key = await _cacheKey(
      audioPath,
      targetSampleCount,
      sizeHint: sizeHint,
      modifiedMsHint: modifiedMsHint,
      audioStreamIndex: audioStreamIndex,
    );
    final memHit = _memoryCache[key];
    if (memHit != null && memHit.isNotEmpty) {
      return WaveformExtractionResult(peaks: memHit, isAuthentic: true);
    }

    // Check disk cache
    try {
      final cacheDir = await _getCacheDir();
      final cacheFile = File(p.join(cacheDir.path, '$key.json'));
      if (await cacheFile.exists()) {
        final decoded = jsonDecode(await cacheFile.readAsString());
        if (decoded is List && decoded.isNotEmpty) {
          final peaks = decoded.map((e) => (e as num).toDouble()).toList();
          _memoryCache[key] = peaks;
          return WaveformExtractionResult(peaks: peaks, isAuthentic: true);
        }
      }
    } catch (_) {}

    // Extract fresh authentic PCM peaks
    try {
      final peaks = (!kIsWeb && !Platform.isAndroid && !Platform.isIOS)
          ? await _extractDesktopStreaming(
              audioPath,
              targetSampleCount,
              audioStreamIndex: audioStreamIndex,
            )
          : await _extractMobileChunked(
              audioPath,
              targetSampleCount,
              audioStreamIndex: audioStreamIndex,
            );

      if (peaks.isEmpty) {
        return const WaveformExtractionResult(
          peaks: [],
          isAuthentic: false,
          errorMessage: 'No audio samples could be decoded from this file',
        );
      }

      _memoryCache[key] = peaks;
      try {
        final cacheDir = await _getCacheDir();
        final cacheFile = File(p.join(cacheDir.path, '$key.json'));
        await cacheFile.writeAsString(jsonEncode(peaks));
      } catch (_) {}

      return WaveformExtractionResult(peaks: peaks, isAuthentic: true);
    } catch (e) {
      debugPrint('[WaveformService] Extraction failed: $e');
      return WaveformExtractionResult(
        peaks: const [],
        isAuthentic: false,
        errorMessage: 'Waveform extraction failed: $e',
      );
    }
  }

  /// Streams raw PCM directly from FFmpeg stdout on Desktop (zero large file allocation).
  Future<List<double>> _extractDesktopStreaming(
    String audioPath,
    int targetSampleCount, {
    int audioStreamIndex = 0,
  }) async {
    final engine = DesktopMediaEngine();
    if (!engine.isReady) {
      await engine.initialize();
    }

    // Decode at 2000 Hz mono s16le to pipe:1 and compute peak buckets incrementally
    final process = await Process.start(engine.ffmpegPath, [
      '-nostdin',
      '-v',
      'error',
      '-i',
      audioPath,
      if (audioStreamIndex > 0) ...['-map', '0:a:$audioStreamIndex'],
      '-vn',
      '-ac',
      '1',
      '-ar',
      '2000',
      '-f',
      's16le',
      'pipe:1',
    ]);

    // Store per-second-block maxes (e.g. every 40 samples = 20ms) so peak count stays tiny in RAM
    final List<double> finePeaks = [];
    int leftoverByte = -1;
    int blockMax = 0;
    int blockCount = 0;
    const int blockSamples = 40; // 20ms per fine sample @ 2000Hz

    final stderrBuf = StringBuffer();
    final stderrDone = process.stderr
        .transform(utf8.decoder)
        .listen(stderrBuf.write)
        .asFuture<void>();

    await for (final chunk in process.stdout) {
      if (chunk.isEmpty) continue;
      int offset = 0;
      if (leftoverByte != -1) {
        final sample = _int16FromBytes(leftoverByte, chunk[0]).abs();
        if (sample > blockMax) blockMax = sample;
        blockCount++;
        if (blockCount >= blockSamples) {
          finePeaks.add((blockMax / 32768.0).clamp(0.02, 1.0));
          blockMax = 0;
          blockCount = 0;
        }
        offset = 1;
        leftoverByte = -1;
      }

      while (offset + 1 < chunk.length) {
        final sample = _int16FromBytes(chunk[offset], chunk[offset + 1]).abs();
        if (sample > blockMax) blockMax = sample;
        blockCount++;
        if (blockCount >= blockSamples) {
          finePeaks.add((blockMax / 32768.0).clamp(0.02, 1.0));
          blockMax = 0;
          blockCount = 0;
        }
        offset += 2;
      }
      if (offset < chunk.length) {
        leftoverByte = chunk[offset];
      }
    }
    if (blockCount > 0) {
      finePeaks.add((blockMax / 32768.0).clamp(0.02, 1.0));
    }

    await stderrDone;
    final exitCode = await process.exitCode;
    if (exitCode != 0 && finePeaks.isEmpty) {
      throw Exception(stderrBuf.toString().trim());
    }

    return _resamplePeaks(finePeaks, targetSampleCount);
  }

  /// Extracts waveform via FFmpegKit on Android and streams-reads the PCM file in 64KB chunks.
  Future<List<double>> _extractMobileChunked(
    String audioPath,
    int targetSampleCount, {
    int audioStreamIndex = 0,
  }) async {
    final cacheDir = await _getCacheDir();
    final tempPcm = File(
      p.join(cacheDir.path, 'pcm_${DateTime.now().microsecondsSinceEpoch}.raw'),
    );

    try {
      final resolvedInput = await MediaMetadataService.resolveFfmpegInput(audioPath);
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        resolvedInput,
        if (audioStreamIndex > 0) ...['-map', '0:a:$audioStreamIndex'],
        '-vn',
        '-ac',
        '1',
        '-ar',
        '2000',
        '-f',
        's16le',
        tempPcm.path,
      ]);
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc) || !await tempPcm.exists()) {
        final logs = await session.getLogsAsString();
        throw Exception(logs.isNotEmpty ? logs : 'FFmpeg decode error');
      }

      final fileLen = await tempPcm.length();
      if (fileLen < 2) return const [];

      if (fileLen <= 16 * 1024 * 1024 && NativeBridgeFfi().isDspLoaded) {
        final bytes = await tempPcm.readAsBytes();
        final nativePeaks = NativeBridgeFfi().extractPcmPeaksI16(
          bytes,
          channels: 1,
          targetBins: targetSampleCount,
        );
        if (nativePeaks != null && nativePeaks.isNotEmpty) {
          return _resamplePeaks(nativePeaks, targetSampleCount);
        }
      }

      final totalSamples = fileLen ~/ 2;
      final samplesPerBucket =
          (totalSamples / targetSampleCount).ceil().clamp(1, totalSamples);
      final peaks = <double>[];

      int currentBucketMax = 0;
      int currentBucketSamples = 0;
      int leftoverByte = -1;

      final stream = tempPcm.openRead();
      await for (final chunk in stream) {
        int offset = 0;
        if (leftoverByte != -1 && chunk.isNotEmpty) {
          final s = _int16FromBytes(leftoverByte, chunk[0]).abs();
          if (s > currentBucketMax) currentBucketMax = s;
          currentBucketSamples++;
          if (currentBucketSamples >= samplesPerBucket) {
            peaks.add((currentBucketMax / 32768.0).clamp(0.02, 1.0));
            currentBucketMax = 0;
            currentBucketSamples = 0;
          }
          offset = 1;
          leftoverByte = -1;
        }
        while (offset + 1 < chunk.length) {
          final s = _int16FromBytes(chunk[offset], chunk[offset + 1]).abs();
          if (s > currentBucketMax) currentBucketMax = s;
          currentBucketSamples++;
          if (currentBucketSamples >= samplesPerBucket) {
            peaks.add((currentBucketMax / 32768.0).clamp(0.02, 1.0));
            currentBucketMax = 0;
            currentBucketSamples = 0;
          }
          offset += 2;
        }
        if (offset < chunk.length) {
          leftoverByte = chunk[offset];
        }
      }
      if (currentBucketSamples > 0 && peaks.length < targetSampleCount) {
        peaks.add((currentBucketMax / 32768.0).clamp(0.02, 1.0));
      }

      return _resamplePeaks(peaks, targetSampleCount);
    } finally {
      if (await tempPcm.exists()) {
        try {
          await tempPcm.delete();
        } catch (_) {}
      }
    }
  }

  static int _int16FromBytes(int low, int high) {
    final unsigned = (high << 8) | low;
    return unsigned >= 0x8000 ? unsigned - 0x10000 : unsigned;
  }

  static List<double> _resamplePeaks(List<double> source, int targetCount) {
    if (source.isEmpty || targetCount <= 0) return const [];
    if (source.length == targetCount) return source;

    final out = <double>[];
    if (source.length > targetCount) {
      for (int i = 0; i < targetCount; i++) {
        final start = (i * source.length / targetCount).floor();
        final end = ((i + 1) * source.length / targetCount)
            .ceil()
            .clamp(start + 1, source.length);
        double maxPeak = 0.0;
        for (int j = start; j < end; j++) {
          if (source[j] > maxPeak) maxPeak = source[j];
        }
        out.add(maxPeak.clamp(0.02, 1.0));
      }
    } else {
      for (int i = 0; i < targetCount; i++) {
        final pos = (i * (source.length - 1)) / (targetCount - 1).clamp(1, targetCount);
        final idx = pos.floor().clamp(0, source.length - 1);
        final next = (idx + 1).clamp(0, source.length - 1);
        final frac = pos - idx;
        final val = source[idx] * (1 - frac) + source[next] * frac;
        out.add(val.clamp(0.02, 1.0));
      }
    }
    return out;
  }

  Future<void> clearCache() async {
    _memoryCache.clear();
    try {
      final dir = await _getCacheDir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
