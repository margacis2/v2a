import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import 'desktop_media_engine.dart';

class OutputValidationResult {
  final bool isValid;
  final String? errorMessage;
  final MediaFile? probedFile;

  const OutputValidationResult({
    required this.isValid,
    this.errorMessage,
    this.probedFile,
  });
}

class MediaMetadataService {
  static final MediaMetadataService _instance = MediaMetadataService._internal();
  factory MediaMetadataService() => _instance;
  MediaMetadataService._internal();

  static Future<String> resolveFfmpegInput(String uriOrPath) async {
    if (!kIsWeb && Platform.isAndroid && uriOrPath.startsWith('content://')) {
      final saf = await FFmpegKitConfig.getSafParameterForRead(uriOrPath);
      if (saf != null && saf.isNotEmpty) return saf;
    }
    return uriOrPath;
  }

  static double? parseFrameRate(String? raw) {
    if (raw == null || raw.isEmpty || raw == '0/0') return null;
    if (raw.contains('/')) {
      final parts = raw.split('/');
      if (parts.length == 2) {
        final numVal = double.tryParse(parts[0]);
        final denVal = double.tryParse(parts[1]);
        if (numVal != null && denVal != null && denVal > 0 && numVal > 0) {
          return double.parse((numVal / denVal).toStringAsFixed(2));
        }
      }
      return null;
    }
    final direct = double.tryParse(raw);
    return (direct != null && direct > 0) ? direct : null;
  }

  /// Inspects a video or audio file (filesystem path OR Android `content://` URI)
  /// and extracts complete stream, codec, subtitle, bitrate, fps, and metadata info.
  Future<MediaFile> analyzeMediaFile(
    String uriOrPath, {
    String? knownFileName,
    int? knownSizeBytes,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().inspectMedia(uriOrPath);
    }

    final isContentUri = uriOrPath.startsWith('content://');
    int sizeBytes = knownSizeBytes ?? 0;

    if (!isContentUri) {
      final file = File(uriOrPath);
      if (!await file.exists()) {
        return MediaFile(
          path: uriOrPath,
          fileName: knownFileName ?? p.basename(uriOrPath),
          sizeBytes: 0,
          duration: Duration.zero,
          extension: p.extension(uriOrPath),
          isCorrupted: true,
          validationError: 'File does not exist or access was revoked',
        );
      }
      sizeBytes = await file.length();
      if (sizeBytes <= 0) {
        return MediaFile(
          path: uriOrPath,
          fileName: knownFileName ?? p.basename(uriOrPath),
          sizeBytes: 0,
          duration: Duration.zero,
          extension: p.extension(uriOrPath),
          isCorrupted: true,
          validationError: 'Media file is empty (0 bytes)',
        );
      }
    }

    final String fileName = knownFileName ?? p.basename(uriOrPath);
    final String extension = p.extension(fileName).toLowerCase();

    try {
      final probeTarget = await resolveFfmpegInput(uriOrPath);
      final session = await FFprobeKit.getMediaInformation(probeTarget);
      final mediaInfo = session.getMediaInformation();

      if (mediaInfo == null) {
        return MediaFile(
          path: uriOrPath,
          contentUri: isContentUri ? uriOrPath : null,
          fileName: fileName,
          sizeBytes: sizeBytes,
          duration: Duration.zero,
          extension: extension,
          isCorrupted: true,
          validationError: 'Unsupported or corrupted container format',
        );
      }

      if (sizeBytes <= 0) {
        final szStr = mediaInfo.getSize();
        sizeBytes = int.tryParse(szStr ?? '') ?? 0;
      }

      // Extract duration
      Duration duration = Duration.zero;
      final durationStr = mediaInfo.getDuration();
      if (durationStr != null && durationStr.isNotEmpty) {
        final secDouble = double.tryParse(durationStr);
        if (secDouble != null && secDouble > 0) {
          duration = Duration(milliseconds: (secDouble * 1000).round());
        }
      }

      final containerFormat = mediaInfo.getFormat();
      final formatTags = _extractTags(mediaInfo.getTags());

      // Parse video, audio, and subtitle streams
      final streams = mediaInfo.getStreams();
      int? videoWidth;
      int? videoHeight;
      String? videoCodec;
      double? frameRate;
      int? videoBitrateKbps;
      final audioTracks = <AudioTrackInfo>[];
      final subtitleTracks = <SubtitleTrackInfo>[];
      AudioMetadataTags? firstAudioTags;

      for (final s in streams) {
        final type = s.getType()?.toLowerCase();
        final props = s.getAllProperties() ?? const {};
        final disposition =
            props['disposition'] as Map<dynamic, dynamic>? ?? const {};
        final isAttachedPic =
            disposition['attached_pic'] == 1 || disposition['attached_pic'] == '1';

        if (type == 'video' && !isAttachedPic && videoCodec == null) {
          videoCodec = s.getCodec();
          videoWidth = s.getWidth()?.toInt();
          videoHeight = s.getHeight()?.toInt();
          frameRate = parseFrameRate(s.getAverageFrameRate()?.toString()) ??
              parseFrameRate(s.getRealFrameRate()?.toString()) ??
              parseFrameRate(props['avg_frame_rate']?.toString()) ??
              parseFrameRate(props['r_frame_rate']?.toString());
          final vBr = int.tryParse(props['bit_rate']?.toString() ?? '') ??
              int.tryParse(s.getBitrate()?.toString() ?? '');
          if (vBr != null && vBr > 0) {
            videoBitrateKbps = (vBr / 1000).round();
          }
        } else if (type == 'audio') {
          final tags = props['tags'] as Map<dynamic, dynamic>? ?? const {};
          final language = tags['language']?.toString();
          final title = tags['title']?.toString();
          final channelLayout = props['channel_layout']?.toString();
          final isDefault = disposition['default'] == 1 ||
              disposition['default'] == '1' ||
              audioTracks.isEmpty;

          int channels = 2;
          final chProp = props['channels'];
          if (chProp is num) {
            channels = chProp.toInt();
          } else if (chProp is String) {
            channels = int.tryParse(chProp) ?? 2;
          }

          int sampleRate = 44100;
          final srProp = props['sample_rate'];
          if (srProp is num) {
            sampleRate = srProp.toInt();
          } else if (srProp is String) {
            sampleRate = int.tryParse(srProp) ?? 44100;
          }

          int bitrateKbps = 0;
          final brProp = props['bit_rate'] ?? s.getBitrate();
          if (brProp is num) {
            bitrateKbps = (brProp / 1000).round();
          } else if (brProp is String) {
            final br = int.tryParse(brProp);
            if (br != null) bitrateKbps = (br / 1000).round();
          }

          firstAudioTags ??= _extractTags(tags);

          final relativeAudioIndex = audioTracks.length;
          audioTracks.add(AudioTrackInfo(
            index: s.getIndex()?.toInt() ?? relativeAudioIndex,
            audioStreamIndex: relativeAudioIndex,
            codec: s.getCodec() ?? 'unknown',
            language: language,
            title: title,
            channels: channels,
            channelLayout: channelLayout,
            sampleRate: sampleRate,
            bitrateKbps: bitrateKbps,
            isDefault: isDefault,
          ));
        } else if (type == 'subtitle') {
          final tags = props['tags'] as Map<dynamic, dynamic>? ?? const {};
          final relativeSubIndex = subtitleTracks.length;
          subtitleTracks.add(SubtitleTrackInfo(
            index: s.getIndex()?.toInt() ?? relativeSubIndex,
            subtitleStreamIndex: relativeSubIndex,
            codec: s.getCodec() ?? 'subrip',
            language: tags['language']?.toString(),
            title: tags['title']?.toString(),
            isDefault: disposition['default'] == 1 || disposition['default'] == '1',
            isForced: disposition['forced'] == 1 || disposition['forced'] == '1',
          ));
        }
      }

      if (duration == Duration.zero) {
        final formatProps = mediaInfo.getAllProperties()?['format'] as Map?;
        final formatDur = double.tryParse(formatProps?['duration']?.toString() ?? '');
        if (formatDur != null && formatDur > 0) {
          duration = Duration(milliseconds: (formatDur * 1000).round());
        }
      }

      if (videoCodec != null && (videoBitrateKbps == null || videoBitrateKbps <= 0)) {
        final totalBr = int.tryParse(mediaInfo.getBitrate() ?? '');
        if (totalBr != null && totalBr > 0) {
          final audioBrSum = audioTracks.fold<int>(0, (s, t) => s + t.bitrateKbps);
          videoBitrateKbps = ((totalBr / 1000).round() - audioBrSum).clamp(0, 500000);
        }
      }

      final mergedTags = _mergeTags(formatTags, firstAudioTags);

      String? validationError;
      if (audioTracks.isEmpty && videoCodec == null) {
        validationError = 'This media file does not contain playable video or audio streams';
      }

      String? thumbnailPath;
      if (videoCodec != null) {
        thumbnailPath = await generateThumbnail(uriOrPath);
      }

      return MediaFile(
        path: uriOrPath,
        contentUri: isContentUri ? uriOrPath : null,
        fileName: fileName,
        sizeBytes: sizeBytes,
        duration: duration,
        extension: extension,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        videoCodec: videoCodec,
        frameRate: frameRate,
        videoBitrateKbps: videoBitrateKbps,
        containerFormat: containerFormat,
        audioTracks: audioTracks,
        subtitleTracks: subtitleTracks,
        embeddedTags: mergedTags,
        thumbnailPath: thumbnailPath,
        isCorrupted: false,
        validationError: validationError,
      );
    } catch (e) {
      return MediaFile(
        path: uriOrPath,
        contentUri: isContentUri ? uriOrPath : null,
        fileName: fileName,
        sizeBytes: sizeBytes,
        duration: Duration.zero,
        extension: extension,
        isCorrupted: true,
        validationError: 'Failed to inspect media file: $e',
      );
    }
  }

  /// Mandatory FFprobe verification gate before any conversion can be marked COMPLETED.
  Future<OutputValidationResult> validateConvertedOutput(
    String outputPath, {
    bool requireNonZeroDuration = true,
  }) async {
    final file = File(outputPath);
    if (!await file.exists()) {
      return const OutputValidationResult(
        isValid: false,
        errorMessage: 'Output validation failed: file does not exist',
      );
    }
    final size = await file.length();
    if (size <= 0) {
      return const OutputValidationResult(
        isValid: false,
        errorMessage: 'Output validation failed: output file is empty (0 bytes)',
      );
    }

    final probed = await analyzeMediaFile(outputPath);
    if (probed.isCorrupted) {
      return OutputValidationResult(
        isValid: false,
        errorMessage:
            'Output validation failed: ${probed.validationError ?? "corrupted container"}',
        probedFile: probed,
      );
    }
    if (probed.audioTracks.isEmpty) {
      return OutputValidationResult(
        isValid: false,
        errorMessage: 'Output validation failed: no valid audio stream found',
        probedFile: probed,
      );
    }
    if (requireNonZeroDuration && probed.duration == Duration.zero) {
      return OutputValidationResult(
        isValid: false,
        errorMessage: 'Output validation failed: probed duration is 0s',
        probedFile: probed,
      );
    }

    return OutputValidationResult(isValid: true, probedFile: probed);
  }

  static AudioMetadataTags _extractTags(Map<dynamic, dynamic>? rawTags) {
    if (rawTags == null || rawTags.isEmpty) return const AudioMetadataTags();
    final map = <String, String>{};
    rawTags.forEach((k, v) {
      if (k != null && v != null) {
        map[k.toString().toLowerCase()] = v.toString();
      }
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

  /// Generates a cached single-frame thumbnail for filesystem path OR Android `content://` URI.
  Future<String?> generateThumbnail(String uriOrPath) async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final thumbDir = Directory(p.join(cacheDir.path, 'v2a_thumbnails'));
      if (!await thumbDir.exists()) {
        await thumbDir.create(recursive: true);
      }

      final fileName =
          '${p.basenameWithoutExtension(uriOrPath)}_${uriOrPath.hashCode.abs()}.jpg';
      final thumbFile = File(p.join(thumbDir.path, fileName));
      if (await thumbFile.exists() && await thumbFile.length() > 0) {
        return thumbFile.path;
      }

      var inputRef = await resolveFfmpegInput(uriOrPath);
      final args = [
        '-y',
        '-ss',
        '00:00:01',
        '-i',
        inputRef,
        '-vframes',
        '1',
        '-q:v',
        '3',
        '-vf',
        'scale=480:-1',
        thumbFile.path,
      ];
      final session = await FFmpegKit.executeWithArguments(args);
      final returnCode = await session.getReturnCode();

      if (ReturnCode.isSuccess(returnCode) &&
          await thumbFile.exists() &&
          await thumbFile.length() > 0) {
        return thumbFile.path;
      }

      inputRef = await resolveFfmpegInput(uriOrPath);
      final fallbackArgs = [
        '-y',
        '-ss',
        '00:00:00',
        '-i',
        inputRef,
        '-vframes',
        '1',
        '-q:v',
        '3',
        '-vf',
        'scale=480:-1',
        thumbFile.path,
      ];
      final fallbackSession = await FFmpegKit.executeWithArguments(fallbackArgs);
      final fbCode = await fallbackSession.getReturnCode();
      if (ReturnCode.isSuccess(fbCode) &&
          await thumbFile.exists() &&
          await thumbFile.length() > 0) {
        return thumbFile.path;
      }
    } catch (_) {}
    return null;
  }

  /// Extracts a text-based embedded subtitle track (`0:s:N`) to a temporary `.srt` file
  /// for offset synchronization or external rendering. Returns null if unsupported.
  Future<String?> extractEmbeddedSubtitleToTemp({
    required String uriOrPath,
    required int subtitleStreamIndex,
  }) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final subDir = Directory(p.join(tempDir.path, 'v2a_subs'));
      if (!await subDir.exists()) await subDir.create(recursive: true);

      final outFile = File(
        p.join(
          subDir.path,
          'sub_${uriOrPath.hashCode.abs()}_$subtitleStreamIndex.srt',
        ),
      );
      if (await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }

      if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
        final engine = DesktopMediaEngine();
        if (!engine.isReady) await engine.initialize();
        final res = await Process.run(engine.ffmpegPath, [
          '-y',
          '-i',
          uriOrPath,
          '-map',
          '0:s:$subtitleStreamIndex',
          '-c:s',
          'srt',
          outFile.path,
        ]);
        if (res.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
          return outFile.path;
        }
        return null;
      }

      final inputRef = await resolveFfmpegInput(uriOrPath);
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        inputRef,
        '-map',
        '0:s:$subtitleStreamIndex',
        '-c:s',
        'srt',
        outFile.path,
      ]);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc) && await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }
    } catch (_) {}
    return null;
  }

  /// Extracts embedded album artwork cover from an audio/container file into cache.
  Future<String?> extractEmbeddedArtworkToTemp(String uriOrPath) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final artDir = Directory(p.join(tempDir.path, 'v2a_artworks'));
      if (!await artDir.exists()) await artDir.create(recursive: true);

      final outFile = File(p.join(artDir.path, 'art_${uriOrPath.hashCode.abs()}.jpg'));
      if (await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }

      if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
        final engine = DesktopMediaEngine();
        if (!engine.isReady) await engine.initialize();
        final res = await Process.run(engine.ffmpegPath, [
          '-y',
          '-i',
          uriOrPath,
          '-an',
          '-vcodec',
          'mjpeg',
          '-vframes',
          '1',
          outFile.path,
        ]);
        if (res.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
          return outFile.path;
        }
        return null;
      }

      final inputRef = await resolveFfmpegInput(uriOrPath);
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        inputRef,
        '-an',
        '-vcodec',
        'mjpeg',
        '-vframes',
        '1',
        outFile.path,
      ]);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc) && await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }
    } catch (_) {}
    return null;
  }

  /// Extracts a selected audio stream from a video or audio container into a lightweight
  /// temporary M4A preview file so the audio editor can preview any video or multi-track stream.
  Future<String?> extractAudioPreviewForEditor({
    required String uriOrPath,
    int audioStreamIndex = 0,
  }) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final prevDir = Directory(p.join(tempDir.path, 'v2a_editor_previews'));
      if (!await prevDir.exists()) await prevDir.create(recursive: true);

      final outFile = File(
        p.join(prevDir.path, 'prev_${uriOrPath.hashCode.abs()}_a$audioStreamIndex.m4a'),
      );
      if (await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }

      if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
        final engine = DesktopMediaEngine();
        if (!engine.isReady) await engine.initialize();
        final res = await Process.run(engine.ffmpegPath, [
          '-y',
          '-i',
          uriOrPath,
          '-map',
          '0:a:$audioStreamIndex',
          '-vn',
          '-c:a',
          'aac',
          '-b:a',
          '128k',
          outFile.path,
        ]);
        if (res.exitCode == 0 && await outFile.exists() && await outFile.length() > 0) {
          return outFile.path;
        }
        return null;
      }

      final inputRef = await resolveFfmpegInput(uriOrPath);
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        inputRef,
        '-map',
        '0:a:$audioStreamIndex',
        '-vn',
        '-c:a',
        'aac',
        '-b:a',
        '128k',
        outFile.path,
      ]);
      final rc = await session.getReturnCode();
      if (ReturnCode.isSuccess(rc) && await outFile.exists() && await outFile.length() > 0) {
        return outFile.path;
      }
    } catch (_) {}
    return null;
  }

  /// Queries genuine FFmpeg engine version and platform capability summary.
  Future<Map<String, String>> probeCapabilities() async {
    final result = <String, String>{
      'Platform': Platform.operatingSystem,
      'OS Version': Platform.operatingSystemVersion,
      'CPU Cores': Platform.numberOfProcessors.toString(),
    };

    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      result['FFmpeg'] = await DesktopMediaEngine().getVersion();
      return result;
    }

    try {
      final session = await FFmpegKit.executeWithArguments(['-version']);
      final output = await session.getOutput() ?? '';
      final firstLine = output.split('\n').firstWhere(
            (l) => l.trim().isNotEmpty,
            orElse: () => 'Bundled FFmpegKit',
          );
      result['FFmpeg'] = firstLine.trim();
    } catch (e) {
      result['FFmpeg'] = 'Unavailable: $e';
    }
    return result;
  }
}
