import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/conversion_job.dart';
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

  /// Inspects a video or audio file and extracts complete metadata without decoding the file
  Future<MediaFile> analyzeMediaFile(String filePath) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return DesktopMediaEngine().inspectMedia(filePath);
    }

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

    try {
      final session = await FFprobeKit.getMediaInformation(filePath);
      final mediaInfo = session.getMediaInformation();

      if (mediaInfo == null) {
        return MediaFile(
          path: filePath,
          fileName: fileName,
          sizeBytes: sizeBytes,
          duration: Duration.zero,
          extension: extension,
          isCorrupted: true,
          validationError: 'Unsupported or corrupted container format',
        );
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

      final formatTags = _extractTags(mediaInfo.getTags());

      // Parse streams
      final streams = mediaInfo.getStreams();
      int? videoWidth;
      int? videoHeight;
      String? videoCodec;
      final audioTracks = <AudioTrackInfo>[];
      AudioMetadataTags? firstAudioTags;

      for (final s in streams) {
        final type = s.getType()?.toLowerCase();
        final disposition =
            s.getAllProperties()?['disposition'] as Map<dynamic, dynamic>? ?? {};
        final isAttachedPic =
            disposition['attached_pic'] == 1 || disposition['attached_pic'] == '1';

        if (type == 'video' && !isAttachedPic && videoCodec == null) {
          videoCodec = s.getCodec();
          videoWidth = s.getWidth()?.toInt();
          videoHeight = s.getHeight()?.toInt();
        } else if (type == 'audio') {
          final tags = s.getAllProperties()?['tags'] as Map<dynamic, dynamic>? ?? {};
          final language = tags['language']?.toString();
          final title = tags['title']?.toString();
          final channelLayout = s.getAllProperties()?['channel_layout']?.toString();
          final isDefault = disposition['default'] == 1 ||
              disposition['default'] == '1' ||
              audioTracks.isEmpty;

          int channels = 2;
          final chProp = s.getAllProperties()?['channels'];
          if (chProp is num) {
            channels = chProp.toInt();
          } else if (chProp is String) {
            channels = int.tryParse(chProp) ?? 2;
          }

          int sampleRate = 44100;
          final srProp = s.getAllProperties()?['sample_rate'];
          if (srProp is num) {
            sampleRate = srProp.toInt();
          } else if (srProp is String) {
            sampleRate = int.tryParse(srProp) ?? 44100;
          }

          int bitrateKbps = 0;
          final brProp = s.getAllProperties()?['bit_rate'];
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
        }
      }

      // If container duration missing, try format bit_rate/size or stream duration
      if (duration == Duration.zero) {
        final formatProps = mediaInfo.getAllProperties()?['format'] as Map?;
        final formatDur = double.tryParse(formatProps?['duration']?.toString() ?? '');
        if (formatDur != null && formatDur > 0) {
          duration = Duration(milliseconds: (formatDur * 1000).round());
        }
      }

      final mergedTags = _mergeTags(formatTags, firstAudioTags);

      String? validationError;
      if (audioTracks.isEmpty) {
        validationError = 'This media file does not contain any audio tracks';
      }

      // Generate thumbnail in background cache only for video files
      String? thumbnailPath;
      if (videoCodec != null) {
        thumbnailPath = await _generateThumbnail(filePath);
      }

      return MediaFile(
        path: filePath,
        fileName: fileName,
        sizeBytes: sizeBytes,
        duration: duration,
        extension: extension,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        videoCodec: videoCodec,
        audioTracks: audioTracks,
        embeddedTags: mergedTags,
        thumbnailPath: thumbnailPath,
        isCorrupted: false,
        validationError: validationError,
      );
    } catch (e) {
      return MediaFile(
        path: filePath,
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

  /// Generates a fast single-frame thumbnail without shell quoting issues
  Future<String?> _generateThumbnail(String videoPath) async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final thumbDir = Directory(p.join(cacheDir.path, 'v2a_thumbnails'));
      if (!await thumbDir.exists()) {
        await thumbDir.create(recursive: true);
      }

      final fileName =
          '${p.basenameWithoutExtension(videoPath)}_${videoPath.hashCode.abs()}.jpg';
      final thumbFile = File(p.join(thumbDir.path, fileName));
      if (await thumbFile.exists() && await thumbFile.length() > 0) {
        return thumbFile.path;
      }

      final args = [
        '-y',
        '-ss',
        '00:00:01',
        '-i',
        videoPath,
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

      final fallbackArgs = [
        '-y',
        '-ss',
        '00:00:00',
        '-i',
        videoPath,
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
