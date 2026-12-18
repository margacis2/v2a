import 'dart:async';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:ffmpeg_kit_flutter_new/statistics.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_file.dart';
import 'conversion_planner.dart';
import 'desktop_media_engine.dart';
import 'media_metadata_service.dart';
import 'media_storage_bridge.dart';
import 'output_manager.dart';
import 'waveform_service.dart';

typedef ProgressCallback = void Function({
  required double progress,
  required double speedRatio,
  required int currentTimeMs,
  required int elapsedSeconds,
  required int estimatedRemainingSeconds,
});

class ConversionResult {
  final bool success;
  final bool isCancelled;
  final String outputPath;
  final int outputSizeBytes;
  final double averageSpeed;
  final String processingMethod;
  final String? errorMessage;
  final String? diagnosticLog;

  ConversionResult({
    required this.success,
    this.isCancelled = false,
    required this.outputPath,
    this.outputSizeBytes = 0,
    this.averageSpeed = 0.0,
    this.processingMethod = '',
    this.errorMessage,
    this.diagnosticLog,
  });
}

class ConversionEngine {
  static final ConversionEngine _instance = ConversionEngine._internal();
  factory ConversionEngine() => _instance;
  ConversionEngine._internal();

  final Map<String, int> _activeSessionIds = {};
  final Set<String> _cancelledJobIds = {};
  Set<String>? _cachedFilters;
  Set<String>? _cachedEncoders;

  bool isStreamCopyCompatible(String sourceCodec, AudioFormat targetFormat) {
    return SmartConversionPlanner.isStreamCopyCompatible(sourceCodec, targetFormat);
  }

  Future<Set<String>> getSupportedFilters() async {
    if (_cachedFilters != null) return _cachedFilters!;
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().getSupportedFilters();
    }
    try {
      final session = await FFmpegKit.executeWithArguments(['-hide_banner', '-filters']);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc)) {
        final output = await session.getOutput();
        _cachedFilters = _parseCapabilities(output);
        return _cachedFilters!;
      }
    } catch (_) {}
    return const {};
  }

  Future<Set<String>> getSupportedEncoders() async {
    if (_cachedEncoders != null) return _cachedEncoders!;
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().getSupportedEncoders();
    }
    try {
      final session = await FFmpegKit.executeWithArguments(['-hide_banner', '-encoders']);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc)) {
        final output = await session.getOutput();
        _cachedEncoders = _parseCapabilities(output);
        return _cachedEncoders!;
      }
    } catch (_) {}
    return const {};
  }

  static Set<String> _parseCapabilities(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    final result = <String>{};
    final lineRegex = RegExp(r'^\s*[A-Z.\-]{2,8}\s+([a-zA-Z0-9_]+)\s+');
    for (final line in raw.split('\n')) {
      final match = lineRegex.firstMatch(line);
      if (match != null) {
        result.add(match.group(1)!.toLowerCase());
      }
    }
    return result;
  }

  /// Marks [jobId] cancelled even if FFmpeg session has not started yet,
  /// and cancels active session immediately if running.
  Future<void> cancelJob(String jobId) async {
    _cancelledJobIds.add(jobId);
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().cancelJob(jobId);
    }
    final sessionId = _activeSessionIds[jobId];
    if (sessionId != null) {
      debugPrint('[ConversionEngine] Cancelling FFmpeg session $sessionId for job $jobId');
      await FFmpegKit.cancel(sessionId);
      _activeSessionIds.remove(jobId);
    }
  }

  void clearCancellationFlag(String jobId) {
    _cancelledJobIds.remove(jobId);
  }

  bool isJobCancelled(String jobId) => _cancelledJobIds.contains(jobId);

  Future<void> cancelSession(String jobId) => cancelJob(jobId);

  List<String> buildCommandArguments({
    required ConversionJob job,
    required String tempOutputPath,
    ConversionPlan? plan,
    String? resolvedInputPath,
  }) =>
      _buildCommandArguments(
        job: job,
        tempOutputPath: tempOutputPath,
        plan: plan,
        resolvedInputPath: resolvedInputPath,
      );

  @visibleForTesting
  List<String> buildCommandArgumentsForTesting({
    required ConversionJob job,
    required String tempOutputPath,
    ConversionPlan? plan,
  }) =>
      buildCommandArguments(
        job: job,
        tempOutputPath: tempOutputPath,
        plan: plan,
      );

  Future<MediaFile> analyzeMediaFileMobile(String filePath) {
    return MediaMetadataService().analyzeMediaFile(filePath);
  }

  /// Executes conversion for [job] with atomic staging, cancellation checks,
  /// genuine progress reporting, and mandatory FFprobe verification.
  Future<ConversionResult> executeConversion({
    required ConversionJob job,
    required ProgressCallback onProgress,
    Future<void> Function()? onFinalizingStage,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().convertAudio(
        job: job,
        onProgress: onProgress,
        onFinalizingStage: onFinalizingStage,
      );
    }

    if (_cancelledJobIds.contains(job.id)) {
      _cancelledJobIds.remove(job.id);
      return ConversionResult(
        success: false,
        isCancelled: true,
        outputPath: '',
        errorMessage: 'Conversion cancelled before start',
      );
    }

    final outputManager = OutputManager();

    // Determine effective target directory
    String effectiveDirectory = job.outputDirectory;
    if (job.destinationMode == DestinationMode.besideOriginalFile &&
        !job.sourcePath.startsWith('content://')) {
      effectiveDirectory = p.dirname(job.sourcePath);
    }
    if (effectiveDirectory.isEmpty || effectiveDirectory.startsWith('content://')) {
      effectiveDirectory = (await outputManager.getActiveOutputDirectory()).path;
    }

    // 1. Storage & space validation
    final estimatedNeeded = (job.sourceSizeBytes > 0
            ? (job.sourceSizeBytes * 0.4).round()
            : 20 * 1024 * 1024)
        .clamp(20 * 1024 * 1024, 512 * 1024 * 1024);
    final storageCheck = await outputManager.verifyStorageDetailed(
      directoryPath: effectiveDirectory,
      estimatedBytes: estimatedNeeded,
    );
    if (!storageCheck.ok) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: storageCheck.errorMessage ??
            'Destination folder is not writable or storage is full: $effectiveDirectory',
      );
    }

    // 2. Plan optimal conversion strategy
    final filters = await getSupportedFilters();
    final encoders = await getSupportedEncoders();
    final plan = SmartConversionPlanner.plan(
      job,
      supportedFilters: filters.isNotEmpty ? filters : null,
      supportedEncoders: encoders.isNotEmpty ? encoders : null,
    );

    if (_cancelledJobIds.contains(job.id)) {
      _cancelledJobIds.remove(job.id);
      return ConversionResult(
        success: false,
        isCancelled: true,
        outputPath: '',
        processingMethod: plan.method.label,
        errorMessage: 'Conversion cancelled before execution',
      );
    }

    // 3. Reserve atomic temporary processing file
    final tempFile = await outputManager.createTemporaryProcessingFile(
      directoryPath: effectiveDirectory,
      extension: job.format.extension,
    );

    // 4. Resolve unique final filename
    final resolvedTargetName = await outputManager.resolveUniqueFileName(
      directoryPath: effectiveDirectory,
      baseName: p.basenameWithoutExtension(job.requestedFileName),
      extension: job.format.extension,
    );

    // 5. Build argument list (resolve Android content:// SAF URI on demand)
    final resolvedInput = await MediaMetadataService.resolveFfmpegInput(job.sourcePath);
    final List<String> args = _buildCommandArguments(
      job: job,
      tempOutputPath: tempFile.path,
      plan: plan,
      resolvedInputPath: resolvedInput,
    );

    debugPrint('[ConversionEngine] Plan: ${plan.method.label} (${plan.reason})');
    debugPrint('[ConversionEngine] Executing: ${args.join(" ")}');

    final stopwatch = Stopwatch()..start();
    final totalDurationMs = job.trimEndMs > job.trimStartMs
        ? (job.trimEndMs - job.trimStartMs)
        : job.sourceDurationMs;

    double latestSpeed = 0.0;
    int latestTimeMs = 0;
    final logLines = <String>[];
    final completer = Completer<ConversionResult>();

    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        stopwatch.stop();
        _activeSessionIds.remove(job.id);

        final wasCancelledFlag = _cancelledJobIds.remove(job.id);
        final returnCode = await session.getReturnCode();

        if (ReturnCode.isCancel(returnCode) || wasCancelledFlag) {
          if (await tempFile.exists()) {
            try {
              await tempFile.delete();
            } catch (_) {}
          }
          completer.complete(ConversionResult(
            success: false,
            isCancelled: true,
            outputPath: '',
            processingMethod: plan.method.label,
            errorMessage: 'Conversion was cancelled by user',
            diagnosticLog: logLines.join('\n'),
          ));
          return;
        }

        if (ReturnCode.isSuccess(returnCode)) {
          if (await tempFile.exists() && await tempFile.length() > 0) {
            try {
              if (onFinalizingStage != null) {
                await onFinalizingStage();
              }
              final finalizedFile = await outputManager.finalizeOutputFile(
                tempFile: tempFile,
                directoryPath: effectiveDirectory,
                targetFileName: resolvedTargetName,
                extension: job.format.extension,
              );
              final outputSize = await finalizedFile.length();

              // Mandatory FFprobe validation gate
              final validation =
                  await MediaMetadataService().validateConvertedOutput(
                finalizedFile.path,
                requireNonZeroDuration: totalDurationMs > 500,
              );
              if (!validation.isValid) {
                try {
                  if (await finalizedFile.exists()) await finalizedFile.delete();
                } catch (_) {}
                completer.complete(ConversionResult(
                  success: false,
                  outputPath: '',
                  processingMethod: plan.method.label,
                  errorMessage: validation.errorMessage ??
                      'FFprobe rejected converted output',
                  diagnosticLog: logLines.join('\n'),
                ));
                return;
              }

              completer.complete(ConversionResult(
                success: true,
                outputPath: finalizedFile.path,
                outputSizeBytes: outputSize,
                averageSpeed: latestSpeed,
                processingMethod: plan.method.label,
                diagnosticLog: logLines.isNotEmpty ? logLines.join('\n') : null,
              ));
            } catch (e) {
              if (await tempFile.exists()) {
                try {
                  await tempFile.delete();
                } catch (_) {}
              }
              completer.complete(ConversionResult(
                success: false,
                outputPath: '',
                processingMethod: plan.method.label,
                errorMessage: 'Failed to finalize output file: $e',
                diagnosticLog: logLines.join('\n'),
              ));
            }
          } else {
            if (await tempFile.exists()) {
              try {
                await tempFile.delete();
              } catch (_) {}
            }
            completer.complete(ConversionResult(
              success: false,
              outputPath: '',
              processingMethod: plan.method.label,
              errorMessage:
                  'Conversion finished but generated an empty or missing output',
              diagnosticLog: logLines.join('\n'),
            ));
          }
        } else {
          final failStackTrace = await session.getFailStackTrace();
          if (await tempFile.exists()) {
            try {
              await tempFile.delete();
            } catch (_) {}
          }
          final tailLogs = logLines.length > 15
              ? logLines.sublist(logLines.length - 15).join('\n')
              : logLines.join('\n');
          completer.complete(ConversionResult(
            success: false,
            outputPath: '',
            processingMethod: plan.method.label,
            errorMessage: failStackTrace ??
                'FFmpeg process failed (exit code ${returnCode?.getValue()})',
            diagnosticLog: tailLogs,
          ));
        }
      },
      (log) {
        final msg = log.getMessage();
        if (msg.trim().isNotEmpty) {
          logLines.add(msg.trimRight());
          if (logLines.length > 120) {
            logLines.removeAt(0);
          }
        }
      },
      (Statistics stats) {
        final timeMs = stats.getTime();
        final speed = stats.getSpeed();

        if (speed > 0) latestSpeed = speed;
        if (timeMs > 0) latestTimeMs = timeMs;

        final double progress;
        int remaining = 0;
        if (totalDurationMs > 0) {
          progress = (latestTimeMs / totalDurationMs).clamp(0.0, 0.96);
          if (progress > 0.02 && latestSpeed > 0) {
            final remainingMs =
                (totalDurationMs - latestTimeMs).clamp(0, totalDurationMs);
            remaining = (remainingMs / (latestSpeed * 1000)).round();
          }
        } else {
          progress = 0.0;
        }

        onProgress(
          progress: progress,
          speedRatio: latestSpeed,
          currentTimeMs: latestTimeMs,
          elapsedSeconds: stopwatch.elapsed.inSeconds,
          estimatedRemainingSeconds: remaining,
        );
      },
    );

    final sessionId = session.getSessionId();
    if (sessionId != null) {
      _activeSessionIds[job.id] = sessionId;
      // Handle race where cancelJob was invoked while executeWithArgumentsAsync was spawning
      if (_cancelledJobIds.contains(job.id)) {
        await FFmpegKit.cancel(sessionId);
      }
    }

    return completer.future;
  }

  List<String> _buildCommandArguments({
    required ConversionJob job,
    required String tempOutputPath,
    ConversionPlan? plan,
    String? resolvedInputPath,
  }) {
    final effectivePlan = plan ?? SmartConversionPlanner.plan(job);
    final List<String> args = ['-y'];

    // Fast seeking before input 0 if trimming is requested
    if (job.trimStartMs > 0) {
      final startSec = job.trimStartMs / 1000.0;
      args.addAll(['-ss', startSec.toStringAsFixed(3)]);
    }

    if (job.trimEndMs > 0 && job.trimEndMs > job.trimStartMs) {
      final durationSec = (job.trimEndMs - job.trimStartMs) / 1000.0;
      args.addAll(['-t', durationSec.toStringAsFixed(3)]);
    }

    args.addAll(['-i', resolvedInputPath ?? job.sourcePath]);

    // Optional artwork input
    final hasArtwork = job.metadata.artworkPath != null &&
        job.metadata.artworkPath!.trim().isNotEmpty &&
        File(job.metadata.artworkPath!).existsSync() &&
        job.format.supportsArtwork;
    if (hasArtwork) {
      args.addAll(['-i', job.metadata.artworkPath!]);
    }

    // Stream mapping: prefer relative audioStreamIndex (0:a:N)
    if (job.audioStreamIndex >= 0) {
      args.addAll(['-vn', '-map', '0:a:${job.audioStreamIndex}']);
    } else if (job.selectedAudioTrackIndex >= 0) {
      args.addAll(['-vn', '-map', '0:${job.selectedAudioTrackIndex}']);
    } else {
      args.addAll(['-vn', '-map', '0:a:0?']);
    }

    if (hasArtwork) {
      args.addAll(['-map', '1:0', '-c:v', 'copy', '-disposition:v:0', 'attached_pic']);
    }

    if (effectivePlan.useStreamCopy) {
      args.addAll(['-c:a', 'copy']);
    } else {
      args.addAll(_buildEncodingArguments(job, effectivePlan));
    }

    if (job.format == AudioFormat.mp3) {
      args.addAll(['-id3v2_version', '3']);
    }

    // Metadata preservation and explicit tag updates
    args.addAll(_buildMetadataArguments(job));

    // Explicit muxer ensures temp output is formatted identically even with dotfile names
    args.addAll(['-f', job.format.ffmpegMuxer, tempOutputPath]);

    return args;
  }

  List<String> _buildEncodingArguments(ConversionJob job, ConversionPlan plan) {
    final List<String> args = ['-c:a', plan.encoder];

    if (job.format.isLossy) {
      if (job.vbrEnabled && job.format.supportsVbr) {
        switch (job.format) {
          case AudioFormat.mp3:
          case AudioFormat.ogg:
            args.addAll(['-q:a', '${job.vbrQuality.clamp(0, 9)}']);
            break;
          case AudioFormat.aac:
          case AudioFormat.m4a:
            // AAC VBR quality scale (~1-5) or fallback bitrate
            final aacQ = (6 - (job.vbrQuality.clamp(0, 8) / 2).round()).clamp(1, 5);
            args.addAll(['-q:a', '$aacQ']);
            break;
          case AudioFormat.opus:
            args.addAll(['-vbr', 'on', '-b:a', '${plan.effectiveBitrateKbps}k']);
            break;
          default:
            args.addAll(['-b:a', '${plan.effectiveBitrateKbps}k']);
            break;
        }
      } else {
        if (job.format == AudioFormat.opus) {
          args.addAll(['-vbr', 'off']);
        }
        args.addAll(['-b:a', '${plan.effectiveBitrateKbps}k']);
      }
    } else if (job.format == AudioFormat.flac) {
      args.addAll(['-compression_level', '5']);
    }

    if (plan.effectiveSampleRateHz > 0) {
      args.addAll(['-ar', '${plan.effectiveSampleRateHz}']);
    }

    if (plan.effectiveChannels != null) {
      args.addAll(['-ac', '${plan.effectiveChannels}']);
    }

    if (plan.filterChain.isNotEmpty) {
      args.addAll(['-af', plan.filterChain.join(',')]);
    }

    return args;
  }

  List<String> _buildMetadataArguments(ConversionJob job) {
    final List<String> args = [];
    final meta = job.metadata;

    if (meta.stripMetadata) {
      args.addAll(['-map_metadata', '-1']);
    } else if (meta.preserveMetadata) {
      args.addAll(['-map_metadata', '0']);
    }

    void addTag(String key, String? val) {
      if (val != null && val.trim().isNotEmpty) {
        args.addAll(['-metadata', '$key=${val.trim()}']);
      }
    }

    addTag('title', meta.title);
    addTag('artist', meta.artist);
    addTag('album', meta.album);
    addTag('album_artist', meta.albumArtist);
    addTag('date', meta.year);
    addTag('genre', meta.genre);
    addTag('track', meta.trackNumber);
    addTag('disc', meta.discNumber);
    addTag('composer', meta.composer);
    addTag('copyright', meta.copyright);
    addTag('comment', meta.comment);
    addTag('lyrics', meta.lyrics);
    if (meta.language != null && meta.language!.trim().isNotEmpty) {
      args.addAll(['-metadata:s:a:0', 'language=${meta.language!.trim()}']);
    }

    if (meta.customTags.isNotEmpty) {
      for (final entry in meta.customTags.entries) {
        if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty) {
          args.addAll(['-metadata', '${entry.key.trim()}=${entry.value.trim()}']);
        }
      }
    }

    return args;
  }

  /// Extracts genuine waveform peaks using WaveformService (no fake peaks on error).
  Future<List<double>> extractWaveformPeaks(
    String audioPath, {
    int targetSampleCount = 120,
  }) async {
    final res = await WaveformService()
        .extractWaveform(audioPath, targetSampleCount: targetSampleCount);
    return res.peaks;
  }

  /// Losslessly updates metadata tags & artwork using `-c:a copy` and atomic replacement.
  Future<ConversionResult> updateAudioMetadataLossless({
    required String sourcePath,
    required AudioMetadataTags metadata,
    String? outputDirectory,
    String? outputBaseName,
    String? sourceFileNameHint,
    bool replaceOriginal = false,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().updateAudioMetadataLossless(
        sourcePath: sourcePath,
        metadata: metadata,
        outputDirectory: outputDirectory,
        outputBaseName: outputBaseName,
        replaceOriginal: replaceOriginal,
      );
    }

    final isContentUri = sourcePath.startsWith('content://');
    int srcSize = 0;
    if (!isContentUri) {
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) {
        return ConversionResult(
          success: false,
          outputPath: '',
          errorMessage: 'Source audio file does not exist',
        );
      }
      srcSize = await srcFile.length();
    }

    final nameHint = sourceFileNameHint ?? p.basename(sourcePath);
    var ext = p.extension(nameHint).replaceAll('.', '').toLowerCase();
    if (ext.isEmpty && isContentUri) {
      final probed = await MediaMetadataService().analyzeMediaFile(sourcePath, knownFileName: nameHint);
      ext = probed.extension.replaceAll('.', '').toLowerCase();
      srcSize = probed.sizeBytes;
    }
    final format = AudioFormat.fromExtension(ext.isEmpty ? 'mp3' : ext);
    final resolvedOutDir = (outputDirectory != null && outputDirectory.isNotEmpty)
        ? outputDirectory
        : (isContentUri
            ? (await OutputManager().getActiveOutputDirectory()).path
            : p.dirname(sourcePath));
    final dirPath = resolvedOutDir;
    final baseName =
        outputBaseName ?? '${p.basenameWithoutExtension(nameHint)}_tagged';
    final outputManager = OutputManager();

    final tempFile = await outputManager.createTemporaryProcessingFile(
      directoryPath: dirPath,
      extension: format.extension,
    );

    final dummyJob = ConversionJob(
      id: 'tag_${DateTime.now().microsecondsSinceEpoch}',
      sourcePath: sourcePath,
      sourceFileName: nameHint,
      sourceSizeBytes: srcSize,
      sourceDurationMs: 0,
      format: format,
      mode: ConversionMode.fastestCompatible,
      metadata: metadata,
      requestedFileName: baseName,
      outputDirectory: dirPath,
    );

    final hasArtwork = metadata.artworkPath != null &&
        metadata.artworkPath!.trim().isNotEmpty &&
        File(metadata.artworkPath!).existsSync() &&
        format.supportsArtwork;

    final resolvedInput = await MediaMetadataService.resolveFfmpegInput(sourcePath);
    final args = <String>['-y', '-i', resolvedInput];
    if (hasArtwork) {
      args.addAll(['-i', metadata.artworkPath!]);
    }
    args.addAll(['-map', '0:a:0', '-c:a', 'copy']);
    if (hasArtwork) {
      args.addAll(['-map', '1:0', '-c:v', 'copy', '-disposition:v:0', 'attached_pic']);
    }
    if (format == AudioFormat.mp3) {
      args.addAll(['-id3v2_version', '3']);
    }
    args.addAll(_buildMetadataArguments(dummyJob));
    args.addAll(['-f', format.ffmpegMuxer, tempFile.path]);

    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc) ||
        !await tempFile.exists() ||
        await tempFile.length() == 0) {
      if (await tempFile.exists()) await tempFile.delete();
      final logs = await session.getLogsAsString();
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Failed to update metadata: $logs',
      );
    }

    final check = await MediaMetadataService()
        .validateConvertedOutput(tempFile.path, requireNonZeroDuration: false);
    if (!check.isValid) {
      if (await tempFile.exists()) await tempFile.delete();
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: check.errorMessage ?? 'Metadata validation failed',
      );
    }

    if (replaceOriginal) {
      if (isContentUri) {
        final ok = await MediaStorageBridge().overwriteSafUriFromFile(
          uri: sourcePath,
          sourcePath: tempFile.path,
        );
        final outLen = await tempFile.length();
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
        if (!ok) {
          return ConversionResult(
            success: false,
            outputPath: '',
            errorMessage: 'Original URI is read-only. Uncheck "Replace original" to save a tagged copy.',
          );
        }
        return ConversionResult(
          success: true,
          outputPath: sourcePath,
          outputSizeBytes: outLen,
          processingMethod: 'Lossless Tag Update (SAF)',
        );
      }
      final saved = await tempFile.rename(sourcePath);
      return ConversionResult(
        success: true,
        outputPath: saved.path,
        outputSizeBytes: await saved.length(),
        processingMethod: 'Lossless Tag Update',
      );
    }

    final targetName = await outputManager.resolveUniqueFileName(
      directoryPath: dirPath,
      baseName: baseName,
      extension: format.extension,
    );
    final finalized = await outputManager.finalizeOutputFile(
      tempFile: tempFile,
      directoryPath: dirPath,
      targetFileName: targetName,
      extension: format.extension,
    );
    return ConversionResult(
      success: true,
      outputPath: finalized.path,
      outputSizeBytes: await finalized.length(),
      processingMethod: 'Lossless Tag Export',
    );
  }

  /// Trims an audio file with millisecond accuracy, optional fades, and FFprobe verification.
  Future<ConversionResult> trimAudioFile({
    required String sourcePath,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    required int startMs,
    required int endMs,
    int audioStreamIndex = 0,
    double volumeGainDb = 0.0,
    bool normalizeLoudness = false,
    double fadeInSec = 0.0,
    double fadeOutSec = 0.0,
    void Function(double progress)? onProgress,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().trimAudioFile(
        sourcePath: sourcePath,
        outputDirectory: outputDirectory,
        baseName: baseName,
        format: format,
        startMs: startMs,
        endMs: endMs,
        audioStreamIndex: audioStreamIndex,
        volumeGainDb: volumeGainDb,
        normalizeLoudness: normalizeLoudness,
        fadeInSec: fadeInSec,
        fadeOutSec: fadeOutSec,
        onProgress: onProgress,
      );
    }

    final isContentUri = sourcePath.startsWith('content://');
    int srcSize = 0;
    if (!isContentUri) {
      final srcFile = File(sourcePath);
      if (!await srcFile.exists()) {
        return ConversionResult(
          success: false,
          outputPath: '',
          errorMessage: 'Source audio file not found',
        );
      }
      srcSize = await srcFile.length();
    }

    final probed = await MediaMetadataService().analyzeMediaFile(sourcePath);
    if (srcSize <= 0) srcSize = probed.sizeBytes;
    final track = probed.trackBySelection(audioStreamIndex: audioStreamIndex) ??
        probed.primaryAudioTrack;
    final srcCodec = track?.codec ?? '';

    final job = ConversionJob(
      id: 'trim_${DateTime.now().microsecondsSinceEpoch}',
      sourcePath: sourcePath,
      sourceFileName: probed.fileName.isNotEmpty ? probed.fileName : p.basename(sourcePath),
      sourceSizeBytes: srcSize,
      sourceDurationMs: probed.duration.inMilliseconds > 0
          ? probed.duration.inMilliseconds
          : endMs,
      selectedAudioTrackIndex: track?.index ?? 0,
      audioStreamIndex: track?.audioStreamIndex ?? audioStreamIndex,
      selectedAudioCodec: srcCodec,
      sourceChannels: track?.channels ?? 2,
      sourceSampleRateHz: track?.sampleRate ?? 44100,
      format: format,
      mode: (isStreamCopyCompatible(srcCodec, format) &&
              volumeGainDb == 0.0 &&
              !normalizeLoudness &&
              fadeInSec == 0.0 &&
              fadeOutSec == 0.0)
          ? ConversionMode.fastestCompatible
          : ConversionMode.reEncode,
      bitrateKbps: format.defaultBitrate,
      sampleRateHz: 0,
      channelMode: ChannelMode.keepOriginal,
      volumeGainDb: volumeGainDb,
      normalizeLoudness: normalizeLoudness,
      trimStartMs: startMs,
      trimEndMs: endMs,
      fadeInSec: fadeInSec,
      fadeOutSec: fadeOutSec,
      requestedFileName: baseName,
      outputDirectory: outputDirectory,
    );

    return executeConversion(
      job: job,
      onProgress: ({
        required double progress,
        required double speedRatio,
        required int currentTimeMs,
        required int elapsedSeconds,
        required int estimatedRemainingSeconds,
      }) {
        onProgress?.call(progress);
      },
    );
  }

  /// Merges multiple audio clips/segments into one continuous output file.
  Future<ConversionResult> mergeAudioSegments({
    required List<String> segmentPaths,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    int bitrateKbps = 192,
    void Function(double progress)? onProgress,
  }) async {
    if (segmentPaths.isEmpty) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'No audio segments provided to merge',
      );
    }

    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().mergeAudioSegments(
        segmentPaths: segmentPaths,
        outputDirectory: outputDirectory,
        baseName: baseName,
        format: format,
        bitrateKbps: bitrateKbps,
        onProgress: onProgress,
      );
    }

    final outputManager = OutputManager();
    final check = await outputManager.verifyStorageDetailed(
      directoryPath: outputDirectory,
      estimatedBytes: 30 * 1024 * 1024,
    );
    if (!check.ok) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: check.errorMessage ?? 'Storage unavailable',
      );
    }

    final tempFile = await outputManager.createTemporaryProcessingFile(
      directoryPath: outputDirectory,
      extension: format.extension,
    );
    final resolvedTarget = await outputManager.resolveUniqueFileName(
      directoryPath: outputDirectory,
      baseName: baseName,
      extension: format.extension,
    );

    final args = <String>['-y'];
    final filterInputs = StringBuffer();
    for (int i = 0; i < segmentPaths.length; i++) {
      final resolvedSeg = await MediaMetadataService.resolveFfmpegInput(segmentPaths[i]);
      args.addAll(['-i', resolvedSeg]);
      filterInputs.write('[$i:a:0]');
    }
    filterInputs.write('concat=n=${segmentPaths.length}:v=0:a=1[outa]');

    args.addAll([
      '-filter_complex',
      filterInputs.toString(),
      '-map',
      '[outa]',
      '-c:a',
      format.ffmpegCodec,
    ]);
    if (format.isLossy) {
      args.addAll(['-b:a', '${bitrateKbps > 0 ? bitrateKbps : format.defaultBitrate}k']);
    }
    if (format == AudioFormat.opus) {
      args.addAll(['-ar', '48000']);
    }
    args.addAll(['-f', format.ffmpegMuxer, tempFile.path]);

    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (ReturnCode.isSuccess(rc) &&
        await tempFile.exists() &&
        await tempFile.length() > 0) {
      final finalized = await outputManager.finalizeOutputFile(
        tempFile: tempFile,
        directoryPath: outputDirectory,
        targetFileName: resolvedTarget,
        extension: format.extension,
      );
      final valid =
          await MediaMetadataService().validateConvertedOutput(finalized.path);
      if (!valid.isValid) {
        if (await finalized.exists()) await finalized.delete();
        return ConversionResult(
          success: false,
          outputPath: '',
          errorMessage: valid.errorMessage ?? 'Merged output failed FFprobe validation',
        );
      }
      onProgress?.call(1.0);
      return ConversionResult(
        success: true,
        outputPath: finalized.path,
        outputSizeBytes: await finalized.length(),
        processingMethod: 'Audio Segment Merge',
      );
    }

    if (await tempFile.exists()) await tempFile.delete();
    final logs = await session.getLogsAsString();
    return ConversionResult(
      success: false,
      outputPath: '',
      errorMessage: 'Merge failed: $logs',
    );
  }
}
