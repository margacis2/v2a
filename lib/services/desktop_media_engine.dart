import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import 'conversion_engine.dart';
import 'conversion_planner.dart';
import 'media_engine.dart';
import 'media_metadata_service.dart';
import 'output_manager.dart';
import 'waveform_service.dart';

enum DesktopEngineMode {
  bundledComplete,
  systemPathLite,
  customConfigured,
  unavailable,
}

class DesktopMediaEngine implements MediaEngine {
  static final DesktopMediaEngine _instance = DesktopMediaEngine._internal();
  factory DesktopMediaEngine() => _instance;
  DesktopMediaEngine._internal();

  static const String keyCustomFfmpeg = 'v2a_custom_ffmpeg_path';
  static const String keyCustomFfprobe = 'v2a_custom_ffprobe_path';

  String? _ffmpegPath;
  String? _ffprobePath;
  DesktopEngineMode _engineMode = DesktopEngineMode.unavailable;
  String _versionString = 'Detecting...';
  Set<String>? _cachedFilters;
  Set<String>? _cachedEncoders;

  final Map<String, Process> _activeProcesses = {};
  final Set<String> _cancelledJobIds = {};
  final Set<String> _pausedJobIds = {};

  DesktopEngineMode get engineMode => _engineMode;
  String get ffmpegPath => _ffmpegPath ?? 'ffmpeg';
  String get ffprobePath => _ffprobePath ?? 'ffprobe';
  bool get isReady => _engineMode != DesktopEngineMode.unavailable;
  bool get isAvailable => isReady;

  @override
  Future<bool> initialize() async {
    _cachedFilters = null;
    _cachedEncoders = null;

    final prefs = await SharedPreferences.getInstance();
    final customFfmpeg = prefs.getString(keyCustomFfmpeg);
    final customFfprobe = prefs.getString(keyCustomFfprobe);

    if (customFfmpeg != null && await _validateExecutable(customFfmpeg)) {
      _ffmpegPath = customFfmpeg;
      _ffprobePath = customFfprobe != null && await _validateExecutable(customFfprobe)
          ? customFfprobe
          : await _findCompanionFfprobe(customFfmpeg);
      _engineMode = DesktopEngineMode.customConfigured;
      _versionString = await _queryVersion(_ffmpegPath!);
      return true;
    }

    final bundledDir = p.join(p.dirname(Platform.resolvedExecutable), 'bin');
    final exeExt = Platform.isWindows ? '.exe' : '';
    final bundledFfmpeg = p.join(bundledDir, 'ffmpeg$exeExt');
    final bundledFfprobe = p.join(bundledDir, 'ffprobe$exeExt');

    if (await _validateExecutable(bundledFfmpeg)) {
      _ffmpegPath = bundledFfmpeg;
      _ffprobePath = await _validateExecutable(bundledFfprobe)
          ? bundledFfprobe
          : 'ffprobe$exeExt';
      _engineMode = DesktopEngineMode.bundledComplete;
      _versionString = await _queryVersion(_ffmpegPath!);
      return true;
    }

    final sideFfmpeg = p.join(p.dirname(Platform.resolvedExecutable), 'ffmpeg$exeExt');
    final sideFfprobe = p.join(p.dirname(Platform.resolvedExecutable), 'ffprobe$exeExt');
    if (await _validateExecutable(sideFfmpeg)) {
      _ffmpegPath = sideFfmpeg;
      _ffprobePath = await _validateExecutable(sideFfprobe)
          ? sideFfprobe
          : 'ffprobe$exeExt';
      _engineMode = DesktopEngineMode.bundledComplete;
      _versionString = await _queryVersion(_ffmpegPath!);
      return true;
    }

    final systemFfmpeg = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    final systemFfprobe = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';

    if (await _validateExecutable(systemFfmpeg)) {
      _ffmpegPath = systemFfmpeg;
      _ffprobePath = await _validateExecutable(systemFfprobe)
          ? systemFfprobe
          : 'ffprobe$exeExt';
      _engineMode = DesktopEngineMode.systemPathLite;
      _versionString = await _queryVersion(_ffmpegPath!);
      return true;
    }

    _engineMode = DesktopEngineMode.unavailable;
    _versionString = 'FFmpeg not detected';
    return false;
  }

  Future<bool> setCustomPaths({
    required String ffmpegPath,
    String? ffprobePath,
  }) async {
    if (await _validateExecutable(ffmpegPath)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyCustomFfmpeg, ffmpegPath);
      if (ffprobePath != null && await _validateExecutable(ffprobePath)) {
        await prefs.setString(keyCustomFfprobe, ffprobePath);
      }
      return await initialize();
    }
    return false;
  }

  Future<void> clearCustomPaths() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyCustomFfmpeg);
    await prefs.remove(keyCustomFfprobe);
    await initialize();
  }

  Future<bool> _validateExecutable(String path) async {
    try {
      final res = await Process.run(path, ['-version']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _findCompanionFfprobe(String ffmpegPath) async {
    final dir = p.dirname(ffmpegPath);
    final ext = Platform.isWindows ? '.exe' : '';
    final candidate = p.join(dir, 'ffprobe$ext');
    if (await _validateExecutable(candidate)) {
      return candidate;
    }
    return 'ffprobe$ext';
  }

  Future<String> _queryVersion(String path) async {
    try {
      final res = await Process.run(path, ['-version']);
      if (res.exitCode == 0) {
        return (res.stdout as String).split('\n').first.trim();
      }
    } catch (_) {}
    return 'FFmpeg (Unknown version)';
  }

  Future<Set<String>> getSupportedFilters() async {
    if (_cachedFilters != null) return _cachedFilters!;
    if (!isReady) await initialize();
    if (!isReady) return const {};
    try {
      final res = await Process.run(ffmpegPath, ['-hide_banner', '-filters']);
      if (res.exitCode == 0) {
        _cachedFilters = _parseCapabilities(res.stdout as String);
        return _cachedFilters!;
      }
    } catch (_) {}
    return const {};
  }

  Future<Set<String>> getSupportedEncoders() async {
    if (_cachedEncoders != null) return _cachedEncoders!;
    if (!isReady) await initialize();
    if (!isReady) return const {};
    try {
      final res = await Process.run(ffmpegPath, ['-hide_banner', '-encoders']);
      if (res.exitCode == 0) {
        _cachedEncoders = _parseCapabilities(res.stdout as String);
        return _cachedEncoders!;
      }
    } catch (_) {}
    return const {};
  }

  static Set<String> _parseCapabilities(String raw) {
    final set = <String>{};
    final lineRegex = RegExp(r'^\s*[A-Z.\-]{2,8}\s+([a-zA-Z0-9_]+)\s+');
    for (final line in raw.split('\n')) {
      final match = lineRegex.firstMatch(line);
      if (match != null) {
        set.add(match.group(1)!.toLowerCase());
      }
    }
    return set;
  }

  static int _parseOutTimeToMs(String outTime) {
    try {
      final parts = outTime.trim().split(':');
      if (parts.length == 3) {
        final hours = int.tryParse(parts[0]) ?? 0;
        final minutes = int.tryParse(parts[1]) ?? 0;
        final seconds = double.tryParse(parts[2]) ?? 0.0;
        return ((hours * 3600 + minutes * 60 + seconds) * 1000).round();
      }
    } catch (_) {}
    return 0;
  }

  @override
  Future<String> getVersion() async {
    if (_engineMode == DesktopEngineMode.unavailable) {
      await initialize();
    }
    return _versionString;
  }

  @override
  Future<MediaFile> inspectMedia(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return MediaFile(
        path: filePath,
        fileName: p.basename(filePath),
        sizeBytes: 0,
        duration: Duration.zero,
        extension: p.extension(filePath),
        isCorrupted: true,
        validationError: 'File does not exist or access was revoked',
      );
    }

    final int sizeBytes = await file.length();
    if (sizeBytes <= 0) {
      return MediaFile(
        path: filePath,
        fileName: p.basename(filePath),
        sizeBytes: 0,
        duration: Duration.zero,
        extension: p.extension(filePath),
        isCorrupted: true,
        validationError: 'Media file is empty (0 bytes)',
      );
    }

    final String fileName = p.basename(filePath);
    final String extension = p.extension(filePath).toLowerCase();

    if (_engineMode == DesktopEngineMode.unavailable) {
      await initialize();
    }

    try {
      final probeArgs = [
        '-v', 'quiet',
        '-print_format', 'json',
        '-show_format',
        '-show_streams',
        filePath,
      ];

      final res = await Process.run(ffprobePath, probeArgs);
      if (res.exitCode != 0) {
        return MediaFile(
          path: filePath,
          fileName: fileName,
          sizeBytes: sizeBytes,
          duration: Duration.zero,
          extension: extension,
          isCorrupted: true,
          validationError: 'Failed to probe media: exit code ${res.exitCode}',
        );
      }

      final jsonMap = jsonDecode(res.stdout as String) as Map<String, dynamic>;
      final format = jsonMap['format'] as Map<String, dynamic>? ?? {};
      final streams = jsonMap['streams'] as List<dynamic>? ?? [];

      Duration duration = Duration.zero;
      final durStr = format['duration']?.toString();
      if (durStr != null) {
        final secDouble = double.tryParse(durStr);
        if (secDouble != null && secDouble > 0) {
          duration = Duration(milliseconds: (secDouble * 1000).round());
        }
      }

      final containerFormat = format['format_name']?.toString();
      int? videoWidth;
      int? videoHeight;
      String? videoCodec;
      double? frameRate;
      int? videoBitrateKbps;
      final audioTracks = <AudioTrackInfo>[];
      final subtitleTracks = <SubtitleTrackInfo>[];
      AudioMetadataTags? firstAudioTags;

      for (final s in streams) {
        final streamMap = s as Map<String, dynamic>;
        final codecType = (streamMap['codec_type'] ?? '').toString().toLowerCase();
        final disposition = streamMap['disposition'] as Map<String, dynamic>? ?? {};
        final isAttachedPic =
            disposition['attached_pic'] == 1 || disposition['attached_pic'] == '1';

        if (codecType == 'video' && !isAttachedPic && videoCodec == null) {
          videoCodec = streamMap['codec_name']?.toString();
          videoWidth = int.tryParse(streamMap['width']?.toString() ?? '');
          videoHeight = int.tryParse(streamMap['height']?.toString() ?? '');
          frameRate = MediaMetadataService.parseFrameRate(
                streamMap['avg_frame_rate']?.toString(),
              ) ??
              MediaMetadataService.parseFrameRate(
                streamMap['r_frame_rate']?.toString(),
              );
          final vBr = int.tryParse(streamMap['bit_rate']?.toString() ?? '');
          if (vBr != null && vBr > 0) {
            videoBitrateKbps = (vBr / 1000).round();
          }
        } else if (codecType == 'audio') {
          final tags = streamMap['tags'] as Map<String, dynamic>? ?? {};
          final language = tags['language']?.toString();
          final title = tags['title']?.toString();
          final channelLayout = streamMap['channel_layout']?.toString();
          final isDefault = disposition['default'] == 1 ||
              disposition['default'] == '1' ||
              audioTracks.isEmpty;

          final channels = int.tryParse(streamMap['channels']?.toString() ?? '') ?? 2;
          final sampleRate = int.tryParse(streamMap['sample_rate']?.toString() ?? '') ?? 44100;
          final rawBitrate = int.tryParse(streamMap['bit_rate']?.toString() ?? '') ?? 0;
          final bitrateKbps = rawBitrate > 0 ? (rawBitrate / 1000).round() : 0;
          final codec = streamMap['codec_name']?.toString() ?? 'unknown';
          final index = int.tryParse(streamMap['index']?.toString() ?? '') ?? audioTracks.length;
          final audioStreamIndex = audioTracks.length;

          firstAudioTags ??= _extractTagsFromMap(tags);

          audioTracks.add(
            AudioTrackInfo(
              index: index,
              audioStreamIndex: audioStreamIndex,
              codec: codec,
              channels: channels,
              sampleRate: sampleRate,
              bitrateKbps: bitrateKbps,
              language: language,
              title: title,
              channelLayout: channelLayout,
              isDefault: isDefault,
            ),
          );
        } else if (codecType == 'subtitle') {
          final tags = streamMap['tags'] as Map<String, dynamic>? ?? {};
          final index = int.tryParse(streamMap['index']?.toString() ?? '') ?? subtitleTracks.length;
          subtitleTracks.add(
            SubtitleTrackInfo(
              index: index,
              subtitleStreamIndex: subtitleTracks.length,
              codec: streamMap['codec_name']?.toString() ?? 'subrip',
              language: tags['language']?.toString(),
              title: tags['title']?.toString(),
              isDefault: disposition['default'] == 1 || disposition['default'] == '1',
              isForced: disposition['forced'] == 1 || disposition['forced'] == '1',
            ),
          );
        }
      }

      if (videoCodec != null && (videoBitrateKbps == null || videoBitrateKbps <= 0)) {
        final totalBr = int.tryParse(format['bit_rate']?.toString() ?? '') ?? 0;
        if (totalBr > 0) {
          final audioSum = audioTracks.fold<int>(0, (s, t) => s + t.bitrateKbps);
          videoBitrateKbps = ((totalBr / 1000).round() - audioSum).clamp(0, 500000);
        }
      }

      final formatTags = _extractTagsFromMap(
          format['tags'] as Map<String, dynamic>? ?? const {});
      final mergedTags = _mergeTags(formatTags, firstAudioTags);

      return MediaFile(
        path: filePath,
        fileName: fileName,
        sizeBytes: sizeBytes,
        duration: duration,
        extension: extension,
        videoCodec: videoCodec,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        frameRate: frameRate,
        videoBitrateKbps: videoBitrateKbps,
        containerFormat: containerFormat,
        audioTracks: audioTracks,
        subtitleTracks: subtitleTracks,
        embeddedTags: mergedTags,
        validationError:
            (audioTracks.isEmpty && videoCodec == null)
                ? 'This file does not contain any playable audio or video streams'
                : null,
      );
    } catch (e) {
      debugPrint('[DesktopMediaEngine] Probe error: $e');
      return MediaFile(
        path: filePath,
        fileName: fileName,
        sizeBytes: sizeBytes,
        duration: Duration.zero,
        extension: extension,
        isCorrupted: true,
        validationError: 'Exception while probing file: $e',
      );
    }
  }

  static AudioMetadataTags _extractTagsFromMap(Map<String, dynamic> rawTags) {
    if (rawTags.isEmpty) return const AudioMetadataTags();
    final map = <String, String>{};
    rawTags.forEach((k, v) {
      if (v != null) map[k.toLowerCase()] = v.toString();
    });
    return AudioMetadataTags(
      title: map['title'],
      artist: map['artist'],
      album: map['album'],
      albumArtist: map['album_artist'] ?? map['albumartist'],
      year: map['date'] ?? map['year'],
      genre: map['genre'],
      trackNumber: map['track'],
      discNumber: map['disc'],
      composer: map['composer'],
      copyright: map['copyright'],
      comment: map['comment'] ?? map['description'],
      lyrics: map['lyrics'] ?? map['unsyncedlyrics'],
      language: map['language'],
    );
  }

  static AudioMetadataTags _mergeTags(
    AudioMetadataTags primary,
    AudioMetadataTags? secondary,
  ) {
    if (secondary == null) return primary;
    String? pick(String? a, String? b) =>
        (a != null && a.trim().isNotEmpty) ? a : b;
    return AudioMetadataTags(
      title: pick(primary.title, secondary.title),
      artist: pick(primary.artist, secondary.artist),
      album: pick(primary.album, secondary.album),
      albumArtist: pick(primary.albumArtist, secondary.albumArtist),
      year: pick(primary.year, secondary.year),
      genre: pick(primary.genre, secondary.genre),
      trackNumber: pick(primary.trackNumber, secondary.trackNumber),
      discNumber: pick(primary.discNumber, secondary.discNumber),
      composer: pick(primary.composer, secondary.composer),
      copyright: pick(primary.copyright, secondary.copyright),
      comment: pick(primary.comment, secondary.comment),
      lyrics: pick(primary.lyrics, secondary.lyrics),
      language: pick(primary.language, secondary.language),
    );
  }

  @override
  Future<ConversionResult> convertAudio({
    required ConversionJob job,
    required ProgressCallback onProgress,
    Future<void> Function()? onFinalizingStage,
  }) async {
    if (_cancelledJobIds.contains(job.id)) {
      _cancelledJobIds.remove(job.id);
      return ConversionResult(
        success: false,
        isCancelled: true,
        outputPath: '',
        errorMessage: 'Conversion cancelled before start',
      );
    }

    if (_engineMode == DesktopEngineMode.unavailable) {
      final ok = await initialize();
      if (!ok) {
        return ConversionResult(
          success: false,
          outputPath: '',
          errorMessage:
              'FFmpeg is not installed or available on this system. Configure FFmpeg in Settings.',
        );
      }
    }

    String effectiveDirectory = job.outputDirectory;
    if (job.destinationMode == DestinationMode.besideOriginalFile) {
      effectiveDirectory = p.dirname(job.sourcePath);
    }

    try {
      final dir = Directory(effectiveDirectory);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    } catch (e) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage:
            'Destination folder cannot be created or accessed: $effectiveDirectory ($e)',
      );
    }

    final outputManager = OutputManager();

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
        errorMessage: 'Conversion cancelled before start',
      );
    }

    final tempFile = await outputManager.createTemporaryProcessingFile(
      directoryPath: effectiveDirectory,
      extension: job.format.extension,
    );

    final resolvedTargetName = await outputManager.resolveUniqueFileName(
      directoryPath: effectiveDirectory,
      baseName: p.basenameWithoutExtension(job.requestedFileName),
      extension: job.format.extension,
    );

    final List<String> rawArgs = ConversionEngine().buildCommandArguments(
      job: job,
      tempOutputPath: tempFile.path,
      plan: plan,
    );

    final List<String> processArgs = ['-nostdin'];
    for (int i = 0; i < rawArgs.length; i++) {
      processArgs.add(rawArgs[i]);
      if (rawArgs[i] == '-y') {
        processArgs.addAll(['-progress', 'pipe:1', '-nostats']);
      }
    }

    debugPrint('[DesktopMediaEngine] Executing: $ffmpegPath ${processArgs.join(" ")}');

    final stopwatch = Stopwatch()..start();
    final totalDurationMs = job.trimEndMs > job.trimStartMs
        ? (job.trimEndMs - job.trimStartMs)
        : job.sourceDurationMs;

    double latestSpeed = 0.0;
    int latestTimeMs = 0;
    int? outTimeUs;
    int? outTimeMsField;
    int? outTimeClockMs;

    try {
      final process = await Process.start(
        ffmpegPath,
        processArgs,
        mode: ProcessStartMode.normal,
      );

      _activeProcesses[job.id] = process;
      if (_cancelledJobIds.contains(job.id)) {
        process.kill(ProcessSignal.sigterm);
      }

      final stdoutDone = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        final eqIdx = line.indexOf('=');
        if (eqIdx <= 0) return;
        final key = line.substring(0, eqIdx).trim();
        final value = line.substring(eqIdx + 1).trim();

        if (key == 'out_time_us') {
          final us = int.tryParse(value);
          if (us != null && us >= 0) outTimeUs = us;
        } else if (key == 'out_time_ms') {
          final us = int.tryParse(value);
          // FFmpeg -progress reports out_time_ms in microseconds across FFmpeg 4-8
          if (us != null && us >= 0) outTimeMsField = us;
        } else if (key == 'out_time') {
          final ms = _parseOutTimeToMs(value);
          if (ms >= 0) outTimeClockMs = ms;
        } else if (key == 'speed') {
          final s = double.tryParse(value.replaceAll('x', '').trim());
          if (s != null && s > 0) latestSpeed = s;
        } else if (key == 'progress') {
          if (outTimeClockMs != null && outTimeClockMs! > 0) {
            latestTimeMs = outTimeClockMs!;
          } else if (outTimeUs != null && outTimeUs! > 0) {
            latestTimeMs = outTimeUs! ~/ 1000;
          } else if (outTimeMsField != null && outTimeMsField! > 0) {
            latestTimeMs = outTimeMsField! ~/ 1000;
          }

          double progress = 0.0;
          int remaining = 0;
          if (totalDurationMs > 0) {
            progress = (latestTimeMs / totalDurationMs).clamp(0.0, 0.96);
            if (progress > 0.02 && latestSpeed > 0) {
              final remMs =
                  (totalDurationMs - latestTimeMs).clamp(0, totalDurationMs);
              remaining = (remMs / (latestSpeed * 1000)).round();
            }
          }

          onProgress(
            progress: progress,
            speedRatio: latestSpeed,
            currentTimeMs: latestTimeMs,
            elapsedSeconds: stopwatch.elapsed.inSeconds,
            estimatedRemainingSeconds: remaining,
          );
        }
      }).asFuture<void>();

      final stderrBuffer = StringBuffer();
      final stderrDone = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((errLine) {
        stderrBuffer.writeln(errLine);
      }).asFuture<void>();

      final exitCode = await process.exitCode;
      await Future.wait([stdoutDone, stderrDone]);
      stopwatch.stop();
      _activeProcesses.remove(job.id);
      _pausedJobIds.remove(job.id);

      final wasCancelled = _cancelledJobIds.remove(job.id);
      if (wasCancelled) {
        if (await tempFile.exists()) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
        return ConversionResult(
          success: false,
          isCancelled: true,
          outputPath: '',
          processingMethod: plan.method.label,
          errorMessage: 'Conversion was cancelled by user',
          diagnosticLog: stderrBuffer.toString().trim(),
        );
      }

      if (exitCode == 0 && await tempFile.exists() && await tempFile.length() > 0) {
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

        // Mandatory FFprobe output validation
        final verifyResult = await inspectMedia(finalizedFile.path);
        if (verifyResult.isCorrupted ||
            verifyResult.audioTracks.isEmpty ||
            (totalDurationMs > 500 && verifyResult.duration == Duration.zero)) {
          try {
            if (await finalizedFile.exists()) await finalizedFile.delete();
          } catch (_) {}
          return ConversionResult(
            success: false,
            outputPath: '',
            processingMethod: plan.method.label,
            errorMessage: verifyResult.validationError ??
                'FFprobe verification failed on generated output',
            diagnosticLog: stderrBuffer.toString().trim(),
          );
        }

        return ConversionResult(
          success: true,
          outputPath: finalizedFile.path,
          outputSizeBytes: outputSize,
          averageSpeed: latestSpeed,
          processingMethod: plan.method.label,
          diagnosticLog: stderrBuffer.toString().trim(),
        );
      }

      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }

      final errText = stderrBuffer.toString().trim();
      return ConversionResult(
        success: false,
        outputPath: '',
        processingMethod: plan.method.label,
        errorMessage: errText.isNotEmpty
            ? errText.split('\n').last
            : 'FFmpeg process returned non-zero exit code: $exitCode',
        diagnosticLog: errText,
      );
    } catch (e) {
      stopwatch.stop();
      _activeProcesses.remove(job.id);
      _cancelledJobIds.remove(job.id);
      _pausedJobIds.remove(job.id);
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Failed to run FFmpeg process: $e',
      );
    }
  }

  /// Pauses a running FFmpeg process on POSIX platforms (macOS/Linux).
  /// Returns false when OS does not support native process signal suspension (e.g., Windows).
  bool pauseActiveProcess(String jobId) {
    if (Platform.isWindows) return false;
    final proc = _activeProcesses[jobId];
    if (proc == null) return false;
    final ok = proc.kill(ProcessSignal.sigstop);
    if (ok) _pausedJobIds.add(jobId);
    return ok;
  }

  bool resumeActiveProcess(String jobId) {
    if (Platform.isWindows) return false;
    final proc = _activeProcesses[jobId];
    if (proc == null || !_pausedJobIds.contains(jobId)) return false;
    final ok = proc.kill(ProcessSignal.sigcont);
    if (ok) _pausedJobIds.remove(jobId);
    return ok;
  }

  @override
  Future<void> cancelJob(String jobId) async {
    _cancelledJobIds.add(jobId);
    final proc = _activeProcesses[jobId];
    if (proc != null) {
      if (_pausedJobIds.contains(jobId) && !Platform.isWindows) {
        proc.kill(ProcessSignal.sigcont);
      }
      proc.kill(ProcessSignal.sigterm);
      Future.delayed(const Duration(milliseconds: 500), () {
        try {
          proc.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      _activeProcesses.remove(jobId);
      _pausedJobIds.remove(jobId);
    }
  }

  @override
  Future<List<double>> extractWaveformPeaks(
    String audioPath, {
    int targetSampleCount = 100,
  }) async {
    final res = await WaveformService()
        .extractWaveform(audioPath, targetSampleCount: targetSampleCount);
    return res.peaks;
  }

  Future<ConversionResult> updateAudioMetadataLossless({
    required String sourcePath,
    required AudioMetadataTags metadata,
    String? outputDirectory,
    String? outputBaseName,
    bool replaceOriginal = false,
  }) async {
    if (_engineMode == DesktopEngineMode.unavailable) {
      await initialize();
    }
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Source audio file does not exist',
      );
    }

    final ext = p.extension(sourcePath).replaceAll('.', '').toLowerCase();
    final format = AudioFormat.fromExtension(ext);
    final dirPath = outputDirectory ?? p.dirname(sourcePath);
    final baseName =
        outputBaseName ?? '${p.basenameWithoutExtension(sourcePath)}_tagged';
    final outputManager = OutputManager();

    final tempFile = await outputManager.createTemporaryProcessingFile(
      directoryPath: dirPath,
      extension: format.extension,
    );

    final hasArtwork = metadata.artworkPath != null &&
        metadata.artworkPath!.trim().isNotEmpty &&
        File(metadata.artworkPath!).existsSync() &&
        format.supportsArtwork;

    final args = <String>['-y', '-nostdin', '-i', sourcePath];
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
    if (metadata.stripMetadata) {
      args.addAll(['-map_metadata', '-1']);
    } else if (metadata.preserveMetadata) {
      args.addAll(['-map_metadata', '0']);
    }
    void addTag(String k, String? v) {
      if (v != null && v.trim().isNotEmpty) {
        args.addAll(['-metadata', '$k=${v.trim()}']);
      }
    }
    addTag('title', metadata.title);
    addTag('artist', metadata.artist);
    addTag('album', metadata.album);
    addTag('album_artist', metadata.albumArtist);
    addTag('date', metadata.year);
    addTag('genre', metadata.genre);
    addTag('track', metadata.trackNumber);
    addTag('disc', metadata.discNumber);
    addTag('composer', metadata.composer);
    addTag('copyright', metadata.copyright);
    addTag('comment', metadata.comment);
    addTag('lyrics', metadata.lyrics);
    if (metadata.language != null && metadata.language!.trim().isNotEmpty) {
      args.addAll(['-metadata:s:a:0', 'language=${metadata.language!.trim()}']);
    }
    metadata.customTags.forEach((k, v) {
      if (k.trim().isNotEmpty && v.trim().isNotEmpty) {
        args.addAll(['-metadata', '${k.trim()}=${v.trim()}']);
      }
    });

    args.addAll(['-f', format.ffmpegMuxer, tempFile.path]);

    final res = await Process.run(ffmpegPath, args);
    if (res.exitCode != 0 ||
        !await tempFile.exists() ||
        await tempFile.length() == 0) {
      if (await tempFile.exists()) await tempFile.delete();
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Metadata update failed: ${res.stderr}',
      );
    }

    final check = await inspectMedia(tempFile.path);
    if (check.isCorrupted || check.audioTracks.isEmpty) {
      if (await tempFile.exists()) await tempFile.delete();
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'FFprobe rejected tagged output file',
      );
    }

    if (replaceOriginal) {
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

  @override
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
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) {
      return ConversionResult(
        success: false,
        outputPath: '',
        errorMessage: 'Source file does not exist',
      );
    }

    final probed = await inspectMedia(sourcePath);
    final track = probed.trackBySelection(audioStreamIndex: audioStreamIndex) ??
        probed.primaryAudioTrack;
    final srcCodec = track?.codec ?? '';

    final job = ConversionJob(
      id: 'trim_${DateTime.now().microsecondsSinceEpoch}',
      sourcePath: sourcePath,
      sourceFileName: p.basename(sourcePath),
      sourceSizeBytes: await srcFile.length(),
      sourceDurationMs: probed.duration.inMilliseconds > 0
          ? probed.duration.inMilliseconds
          : endMs,
      selectedAudioTrackIndex: track?.index ?? 0,
      audioStreamIndex: track?.audioStreamIndex ?? audioStreamIndex,
      selectedAudioCodec: srcCodec,
      sourceChannels: track?.channels ?? 2,
      sourceSampleRateHz: track?.sampleRate ?? 44100,
      format: format,
      mode: (SmartConversionPlanner.isStreamCopyCompatible(srcCodec, format) &&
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

    return convertAudio(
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

  Future<ConversionResult> mergeAudioSegments({
    required List<String> segmentPaths,
    required String outputDirectory,
    required String baseName,
    required AudioFormat format,
    int bitrateKbps = 192,
    void Function(double progress)? onProgress,
  }) async {
    if (_engineMode == DesktopEngineMode.unavailable) {
      await initialize();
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

    final args = <String>['-y', '-nostdin'];
    final filterInputs = StringBuffer();
    for (int i = 0; i < segmentPaths.length; i++) {
      args.addAll(['-i', segmentPaths[i]]);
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

    final res = await Process.run(ffmpegPath, args);
    if (res.exitCode == 0 && await tempFile.exists() && await tempFile.length() > 0) {
      final finalized = await outputManager.finalizeOutputFile(
        tempFile: tempFile,
        directoryPath: outputDirectory,
        targetFileName: resolvedTarget,
        extension: format.extension,
      );
      final probe = await inspectMedia(finalized.path);
      if (probe.isCorrupted || probe.audioTracks.isEmpty) {
        if (await finalized.exists()) await finalized.delete();
        return ConversionResult(
          success: false,
          outputPath: '',
          errorMessage: 'Merged output failed FFprobe validation',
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
    return ConversionResult(
      success: false,
      outputPath: '',
      errorMessage: 'Merge failed: ${res.stderr}',
    );
  }

  @override
  Future<String?> extractThumbnail(
    String videoPath,
    String outputPath, {
    int timestampMs = 1000,
  }) async {
    if (_engineMode == DesktopEngineMode.unavailable) {
      await initialize();
    }

    try {
      final sec = (timestampMs / 1000.0).toStringAsFixed(3);
      final args = [
        '-y',
        '-nostdin',
        '-ss',
        sec,
        '-i',
        videoPath,
        '-vframes',
        '1',
        '-q:v',
        '2',
        outputPath,
      ];

      final res = await Process.run(ffmpegPath, args);
      if (res.exitCode == 0 && await File(outputPath).exists()) {
        return outputPath;
      }
    } catch (e) {
      debugPrint('[DesktopMediaEngine] Thumbnail extraction error: $e');
    }
    return null;
  }
}
