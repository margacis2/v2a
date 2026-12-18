import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'conversion_job.dart';
import 'media_file.dart';

enum MediaCategory {
  video('Video'),
  audio('Audio');

  final String label;
  const MediaCategory(this.label);
}

enum MediaSourceLocation {
  mediastore('Device Library'),
  saf('Imported Document (SAF)'),
  converted('Converted Output'),
  edited('Edited Export'),
  shared('Shared File'),
  filesystem('Local Folder');

  final String label;
  const MediaSourceLocation(this.label);
}

enum MediaAvailability {
  available('Available'),
  missing('Missing'),
  permissionRevoked('Permission Revoked');

  final String label;
  const MediaAvailability(this.label);
}

class SubtitleTrackInfo {
  final int index; // Container stream index
  final int subtitleStreamIndex; // Relative subtitle track index (0:s:N)
  final String codec;
  final String? language;
  final String? title;
  final bool isDefault;
  final bool isForced;

  const SubtitleTrackInfo({
    required this.index,
    this.subtitleStreamIndex = 0,
    required this.codec,
    this.language,
    this.title,
    this.isDefault = false,
    this.isForced = false,
  });

  String get displayName {
    final parts = <String>['Subtitle ${subtitleStreamIndex + 1}'];
    if (language != null && language!.isNotEmpty && language != 'und') {
      parts.add(language!.toUpperCase());
    }
    if (title != null && title!.isNotEmpty) {
      parts.add('"$title"');
    }
    parts.add(codec.toUpperCase());
    if (isForced) parts.add('(Forced)');
    if (isDefault) parts.add('(Default)');
    return parts.join(' • ');
  }

  bool get isTextBased {
    final c = codec.toLowerCase();
    return c.contains('subrip') ||
        c == 'srt' ||
        c.contains('ass') ||
        c.contains('ssa') ||
        c.contains('webvtt') ||
        c.contains('mov_text') ||
        c.contains('text');
  }

  Map<String, dynamic> toMap() => {
        'index': index,
        'subtitleStreamIndex': subtitleStreamIndex,
        'codec': codec,
        'language': language,
        'title': title,
        'isDefault': isDefault ? 1 : 0,
        'isForced': isForced ? 1 : 0,
      };

  factory SubtitleTrackInfo.fromMap(Map<String, dynamic> map) {
    return SubtitleTrackInfo(
      index: map['index'] as int? ?? 0,
      subtitleStreamIndex: map['subtitleStreamIndex'] as int? ?? 0,
      codec: map['codec'] as String? ?? 'subrip',
      language: map['language'] as String?,
      title: map['title'] as String?,
      isDefault: (map['isDefault'] as int? ?? 0) == 1,
      isForced: (map['isForced'] as int? ?? 0) == 1,
    );
  }
}

class ExternalSubtitleAttachment {
  final String id;
  final String assetId;
  final String uri;
  final String fileName;
  final String mimeType;
  final String language;
  final int offsetMs;
  final DateTime addedAt;

  const ExternalSubtitleAttachment({
    required this.id,
    required this.assetId,
    required this.uri,
    required this.fileName,
    this.mimeType = 'application/x-subrip',
    this.language = 'und',
    this.offsetMs = 0,
    required this.addedAt,
  });

  ExternalSubtitleAttachment copyWith({int? offsetMs}) {
    return ExternalSubtitleAttachment(
      id: id,
      assetId: assetId,
      uri: uri,
      fileName: fileName,
      mimeType: mimeType,
      language: language,
      offsetMs: offsetMs ?? this.offsetMs,
      addedAt: addedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'assetId': assetId,
        'uri': uri,
        'fileName': fileName,
        'mimeType': mimeType,
        'language': language,
        'offsetMs': offsetMs,
        'addedAt': addedAt.toIso8601String(),
      };

  factory ExternalSubtitleAttachment.fromMap(Map<String, dynamic> map) {
    return ExternalSubtitleAttachment(
      id: map['id'] as String,
      assetId: map['assetId'] as String,
      uri: map['uri'] as String,
      fileName: map['fileName'] as String,
      mimeType: map['mimeType'] as String? ?? 'application/x-subrip',
      language: map['language'] as String? ?? 'und',
      offsetMs: map['offsetMs'] as int? ?? 0,
      addedAt: DateTime.tryParse(map['addedAt'] as String? ?? '') ?? DateTime.now(),
    );
  }
}

class SubtitleStyleConfig {
  final bool enabled;
  final double fontScale;
  final double bottomFraction;
  final int textColorArgb;
  final int bgColorArgb;
  final int offsetMs;

  const SubtitleStyleConfig({
    this.enabled = false,
    this.fontScale = 1.0,
    this.bottomFraction = 0.08,
    this.textColorArgb = 0xFFFFFFFF,
    this.bgColorArgb = 0x91000000,
    this.offsetMs = 0,
  });

  SubtitleStyleConfig copyWith({
    bool? enabled,
    double? fontScale,
    double? bottomFraction,
    int? textColorArgb,
    int? bgColorArgb,
    int? offsetMs,
  }) {
    return SubtitleStyleConfig(
      enabled: enabled ?? this.enabled,
      fontScale: fontScale ?? this.fontScale,
      bottomFraction: bottomFraction ?? this.bottomFraction,
      textColorArgb: textColorArgb ?? this.textColorArgb,
      bgColorArgb: bgColorArgb ?? this.bgColorArgb,
      offsetMs: offsetMs ?? this.offsetMs,
    );
  }
}

class MediaFolderGroup {
  final String name;
  final String bucketId;
  final String relativePath;
  final String volumeName;
  final int videoCount;
  final int audioCount;
  final int totalCount;
  final DateTime latestModifiedAt;

  const MediaFolderGroup({
    required this.name,
    required this.bucketId,
    this.relativePath = '',
    this.volumeName = 'external',
    this.videoCount = 0,
    this.audioCount = 0,
    this.totalCount = 0,
    required this.latestModifiedAt,
  });
}

class MediaAsset {
  final String id;
  final String contentUri;
  final String? filePath;
  final int? mediaStoreId;
  final String originalFileName;
  final String displayName;
  final String mimeType;
  final String extension;
  final MediaCategory category;
  final int durationMs;
  final int sizeBytes;

  // Video info
  final int? videoWidth;
  final int? videoHeight;
  final String? videoCodec;
  final double? frameRate;
  final int? videoBitrateKbps;
  final String? containerFormat;

  // Primary audio summary
  final String? audioCodec;
  final int? audioBitrateKbps;
  final int? sampleRateHz;
  final int? channelCount;
  final String? channelLayout;

  // Rich streams & metadata
  final List<AudioTrackInfo> audioTracks;
  final List<SubtitleTrackInfo> subtitleTracks;
  final AudioMetadataTags embeddedTags;

  // Visuals & lifecycle
  final String? thumbnailPath;
  final String? artworkPath;
  final DateTime importDate;
  final DateTime modifiedAt;
  final MediaSourceLocation sourceLocation;
  final String folderName;
  final String? relativePath;
  final MediaAvailability availabilityStatus;
  final bool isAnalyzed;
  final int analyzedSizeBytes;
  final int analyzedModifiedMs;
  final int lastPlaybackPositionMs;
  final DateTime? lastPlayedAt;

  const MediaAsset({
    required this.id,
    required this.contentUri,
    this.filePath,
    this.mediaStoreId,
    required this.originalFileName,
    required this.displayName,
    required this.mimeType,
    required this.extension,
    required this.category,
    this.durationMs = 0,
    this.sizeBytes = 0,
    this.videoWidth,
    this.videoHeight,
    this.videoCodec,
    this.frameRate,
    this.videoBitrateKbps,
    this.containerFormat,
    this.audioCodec,
    this.audioBitrateKbps,
    this.sampleRateHz,
    this.channelCount,
    this.channelLayout,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.embeddedTags = const AudioMetadataTags(),
    this.thumbnailPath,
    this.artworkPath,
    required this.importDate,
    required this.modifiedAt,
    this.sourceLocation = MediaSourceLocation.mediastore,
    this.folderName = 'Storage',
    this.relativePath,
    this.availabilityStatus = MediaAvailability.available,
    this.isAnalyzed = false,
    this.analyzedSizeBytes = 0,
    this.analyzedModifiedMs = 0,
    this.lastPlaybackPositionMs = 0,
    this.lastPlayedAt,
  });

  static const Set<String> videoExtensions = {
    'mp4', 'mkv', 'mov', 'avi', 'webm', 'flv', '3gp', 'mpeg', 'mpg', 'ts', 'mts', 'm4v', 'wmv',
  };

  static const Set<String> audioExtensions = {
    'mp3', 'aac', 'm4a', 'wav', 'flac', 'ogg', 'opus', 'aiff', 'aif', 'wma',
  };

  /// Computes a deterministic canonical ID so repeated imports of the same URI or
  /// file always map to one persistent MediaAsset record.
  static String computeCanonicalId({
    String? contentUri,
    String? filePath,
    int? mediaStoreId,
  }) {
    final normalizedUri = (contentUri ?? '').trim();
    if (normalizedUri.startsWith('content://')) {
      return sha256.convert(utf8.encode('uri:$normalizedUri')).toString().substring(0, 24);
    }
    if (mediaStoreId != null && mediaStoreId > 0) {
      return sha256.convert(utf8.encode('ms:$mediaStoreId')).toString().substring(0, 24);
    }
    final normalizedPath = p.normalize((filePath ?? normalizedUri).trim());
    return sha256.convert(utf8.encode('path:$normalizedPath')).toString().substring(0, 24);
  }

  /// Resolves the best source string for playback/FFmpeg without unnecessary copying.
  /// On Android prefers readable filesystem path for zero-overhead local FFmpeg if accessible,
  /// else falls back to primary `contentUri`.
  String get executableInputRef {
    if (filePath != null && filePath!.isNotEmpty) return filePath!;
    return contentUri;
  }

  /// Best URI string for Android Media3 ExoPlayer / `just_audio` native playback.
  String get playbackUri {
    if (contentUri.startsWith('content://') || contentUri.startsWith('file://')) {
      return contentUri;
    }
    return filePath ?? contentUri;
  }

  bool get isVideo => category == MediaCategory.video;
  bool get isAudio => category == MediaCategory.audio;
  bool get hasAudioTracks => audioTracks.isNotEmpty || (audioCodec != null && audioCodec!.isNotEmpty);
  bool get hasSubtitles => subtitleTracks.isNotEmpty;
  bool get isAvailable => availabilityStatus == MediaAvailability.available;

  bool get needsReanalysis {
    if (!isAnalyzed) return true;
    if (sizeBytes > 0 && analyzedSizeBytes != sizeBytes) return true;
    if (modifiedAt.millisecondsSinceEpoch > 0 &&
        analyzedModifiedMs > 0 &&
        (analyzedModifiedMs - modifiedAt.millisecondsSinceEpoch).abs() > 2000) {
      return true;
    }
    return false;
  }

  Duration get duration => Duration(milliseconds: durationMs.clamp(0, 86400000 * 7));

  String get resolutionString {
    if (videoWidth != null && videoHeight != null && videoWidth! > 0 && videoHeight! > 0) {
      return '${videoWidth}x$videoHeight';
    }
    return '';
  }

  String get formattedDuration {
    if (durationMs <= 0) return '--:--';
    final d = duration;
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get formattedSize {
    if (sizeBytes <= 0) return '0 B';
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }

  String get titleOrFileName {
    final t = embeddedTags.title?.trim();
    return (t != null && t.isNotEmpty) ? t : displayName;
  }

  MediaFile toMediaFile() {
    final effectiveTracks = audioTracks.isNotEmpty
        ? audioTracks
        : ((audioCodec != null && audioCodec!.isNotEmpty)
            ? [
                AudioTrackInfo(
                  index: 0,
                  audioStreamIndex: 0,
                  codec: audioCodec!,
                  channels: channelCount ?? 2,
                  channelLayout: channelLayout,
                  sampleRate: sampleRateHz ?? 44100,
                  bitrateKbps: audioBitrateKbps ?? 0,
                  isDefault: true,
                ),
              ]
            : const <AudioTrackInfo>[]);

    return MediaFile(
      path: (filePath != null && filePath!.isNotEmpty) ? filePath! : contentUri,
      contentUri: contentUri,
      fileName: displayName,
      sizeBytes: sizeBytes,
      duration: duration,
      extension: extension,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      videoCodec: videoCodec,
      frameRate: frameRate,
      videoBitrateKbps: videoBitrateKbps,
      containerFormat: containerFormat,
      audioTracks: effectiveTracks,
      subtitleTracks: subtitleTracks,
      embeddedTags: embeddedTags,
      thumbnailPath: thumbnailPath ?? artworkPath,
      isCorrupted: availabilityStatus != MediaAvailability.available,
      validationError: availabilityStatus == MediaAvailability.available
          ? null
          : 'Media ${availabilityStatus.label}',
    );
  }

  factory MediaAsset.fromMediaFile(
    MediaFile file, {
    String? contentUri,
    MediaSourceLocation sourceLocation = MediaSourceLocation.filesystem,
    String? folderName,
    String? relativePath,
  }) {
    final resolvedUri = (contentUri ?? file.contentUri ?? file.path).trim();
    final localPath = resolvedUri.startsWith('content://') ? null : file.path;
    final cleanExt = file.extension.toLowerCase().replaceAll('.', '');
    final isVideo = file.hasVideo || videoExtensions.contains(cleanExt);
    final primaryAudio = file.primaryAudioTrack;
    final now = DateTime.now();

    return MediaAsset(
      id: computeCanonicalId(contentUri: resolvedUri, filePath: localPath ?? file.path),
      contentUri: resolvedUri,
      filePath: localPath,
      originalFileName: file.fileName,
      displayName: file.fileName,
      mimeType: isVideo
          ? 'video/${cleanExt.isEmpty ? "mp4" : cleanExt}'
          : 'audio/${cleanExt.isEmpty ? "mpeg" : cleanExt}',
      extension: cleanExt.isEmpty ? '' : '.$cleanExt',
      category: isVideo ? MediaCategory.video : MediaCategory.audio,
      durationMs: file.duration.inMilliseconds,
      sizeBytes: file.sizeBytes,
      videoWidth: file.videoWidth,
      videoHeight: file.videoHeight,
      videoCodec: file.videoCodec,
      frameRate: file.frameRate,
      videoBitrateKbps: file.videoBitrateKbps,
      containerFormat: file.containerFormat,
      audioCodec: primaryAudio?.codec,
      audioBitrateKbps: primaryAudio?.bitrateKbps,
      sampleRateHz: primaryAudio?.sampleRate,
      channelCount: primaryAudio?.channels,
      channelLayout: primaryAudio?.channelLayout,
      audioTracks: file.audioTracks,
      subtitleTracks: file.subtitleTracks,
      embeddedTags: file.embeddedTags ?? const AudioMetadataTags(),
      thumbnailPath: file.thumbnailPath,
      artworkPath: isVideo ? null : file.thumbnailPath,
      importDate: now,
      modifiedAt: now,
      sourceLocation: sourceLocation,
      folderName: folderName ??
          (localPath != null ? p.basename(p.dirname(localPath)) : 'Imported'),
      relativePath: relativePath ?? (localPath != null ? p.dirname(localPath) : null),
      availabilityStatus: file.isCorrupted
          ? MediaAvailability.missing
          : MediaAvailability.available,
      isAnalyzed: !file.isCorrupted,
      analyzedSizeBytes: file.sizeBytes,
      analyzedModifiedMs: now.millisecondsSinceEpoch,
    );
  }

  MediaAsset copyWith({
    String? filePath,
    String? displayName,
    int? durationMs,
    int? sizeBytes,
    int? videoWidth,
    int? videoHeight,
    String? videoCodec,
    double? frameRate,
    int? videoBitrateKbps,
    String? containerFormat,
    String? audioCodec,
    int? audioBitrateKbps,
    int? sampleRateHz,
    int? channelCount,
    String? channelLayout,
    List<AudioTrackInfo>? audioTracks,
    List<SubtitleTrackInfo>? subtitleTracks,
    AudioMetadataTags? embeddedTags,
    String? thumbnailPath,
    String? artworkPath,
    DateTime? modifiedAt,
    String? folderName,
    String? relativePath,
    MediaAvailability? availabilityStatus,
    bool? isAnalyzed,
    int? analyzedSizeBytes,
    int? analyzedModifiedMs,
    int? lastPlaybackPositionMs,
    DateTime? lastPlayedAt,
  }) {
    return MediaAsset(
      id: id,
      contentUri: contentUri,
      filePath: filePath ?? this.filePath,
      mediaStoreId: mediaStoreId,
      originalFileName: originalFileName,
      displayName: displayName ?? this.displayName,
      mimeType: mimeType,
      extension: extension,
      category: category,
      durationMs: durationMs ?? this.durationMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      videoCodec: videoCodec ?? this.videoCodec,
      frameRate: frameRate ?? this.frameRate,
      videoBitrateKbps: videoBitrateKbps ?? this.videoBitrateKbps,
      containerFormat: containerFormat ?? this.containerFormat,
      audioCodec: audioCodec ?? this.audioCodec,
      audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
      sampleRateHz: sampleRateHz ?? this.sampleRateHz,
      channelCount: channelCount ?? this.channelCount,
      channelLayout: channelLayout ?? this.channelLayout,
      audioTracks: audioTracks ?? this.audioTracks,
      subtitleTracks: subtitleTracks ?? this.subtitleTracks,
      embeddedTags: embeddedTags ?? this.embeddedTags,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      artworkPath: artworkPath ?? this.artworkPath,
      importDate: importDate,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      sourceLocation: sourceLocation,
      folderName: folderName ?? this.folderName,
      relativePath: relativePath ?? this.relativePath,
      availabilityStatus: availabilityStatus ?? this.availabilityStatus,
      isAnalyzed: isAnalyzed ?? this.isAnalyzed,
      analyzedSizeBytes: analyzedSizeBytes ?? this.analyzedSizeBytes,
      analyzedModifiedMs: analyzedModifiedMs ?? this.analyzedModifiedMs,
      lastPlaybackPositionMs: lastPlaybackPositionMs ?? this.lastPlaybackPositionMs,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'contentUri': contentUri,
      'filePath': filePath,
      'mediaStoreId': mediaStoreId,
      'originalFileName': originalFileName,
      'displayName': displayName,
      'mimeType': mimeType,
      'extension': extension,
      'category': category.name,
      'durationMs': durationMs,
      'sizeBytes': sizeBytes,
      'videoWidth': videoWidth,
      'videoHeight': videoHeight,
      'videoCodec': videoCodec,
      'frameRate': frameRate,
      'videoBitrateKbps': videoBitrateKbps,
      'containerFormat': containerFormat,
      'audioCodec': audioCodec,
      'audioBitrateKbps': audioBitrateKbps,
      'sampleRateHz': sampleRateHz,
      'channelCount': channelCount,
      'channelLayout': channelLayout,
      'audioTracksJson': jsonEncode(audioTracks.map((t) => t.toMap()).toList()),
      'subtitleTracksJson': jsonEncode(subtitleTracks.map((s) => s.toMap()).toList()),
      'embeddedTagsJson': jsonEncode(embeddedTags.toMap()),
      'thumbnailPath': thumbnailPath,
      'artworkPath': artworkPath,
      'importDate': importDate.toIso8601String(),
      'modifiedAt': modifiedAt.toIso8601String(),
      'sourceLocation': sourceLocation.name,
      'folderName': folderName,
      'relativePath': relativePath,
      'availabilityStatus': availabilityStatus.name,
      'isAnalyzed': isAnalyzed ? 1 : 0,
      'analyzedSizeBytes': analyzedSizeBytes,
      'analyzedModifiedMs': analyzedModifiedMs,
      'lastPlaybackPositionMs': lastPlaybackPositionMs,
      'lastPlayedAt': lastPlayedAt?.toIso8601String(),
    };
  }

  factory MediaAsset.fromMap(Map<String, dynamic> map) {
    final parsedAudio = <AudioTrackInfo>[];
    final rawAudio = map['audioTracksJson'] as String?;
    if (rawAudio != null && rawAudio.isNotEmpty) {
      try {
        final list = jsonDecode(rawAudio);
        if (list is List) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              parsedAudio.add(AudioTrackInfo.fromMap(item));
            } else if (item is Map) {
              parsedAudio.add(AudioTrackInfo.fromMap(Map<String, dynamic>.from(item)));
            }
          }
        }
      } catch (_) {}
    }

    final parsedSubs = <SubtitleTrackInfo>[];
    final rawSubs = map['subtitleTracksJson'] as String?;
    if (rawSubs != null && rawSubs.isNotEmpty) {
      try {
        final list = jsonDecode(rawSubs);
        if (list is List) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              parsedSubs.add(SubtitleTrackInfo.fromMap(item));
            } else if (item is Map) {
              parsedSubs.add(SubtitleTrackInfo.fromMap(Map<String, dynamic>.from(item)));
            }
          }
        }
      } catch (_) {}
    }

    AudioMetadataTags tags = const AudioMetadataTags();
    final rawTags = map['embeddedTagsJson'] as String?;
    if (rawTags != null && rawTags.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTags);
        if (decoded is Map) {
          tags = AudioMetadataTags.fromMap(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    return MediaAsset(
      id: map['id'] as String,
      contentUri: map['contentUri'] as String? ?? '',
      filePath: map['filePath'] as String?,
      mediaStoreId: map['mediaStoreId'] as int?,
      originalFileName: map['originalFileName'] as String? ?? '',
      displayName: map['displayName'] as String? ?? '',
      mimeType: map['mimeType'] as String? ?? '',
      extension: map['extension'] as String? ?? '',
      category: MediaCategory.values.firstWhere(
        (c) => c.name == map['category'],
        orElse: () => MediaCategory.audio,
      ),
      durationMs: map['durationMs'] as int? ?? 0,
      sizeBytes: map['sizeBytes'] as int? ?? 0,
      videoWidth: map['videoWidth'] as int?,
      videoHeight: map['videoHeight'] as int?,
      videoCodec: map['videoCodec'] as String?,
      frameRate: (map['frameRate'] as num?)?.toDouble(),
      videoBitrateKbps: map['videoBitrateKbps'] as int?,
      containerFormat: map['containerFormat'] as String?,
      audioCodec: map['audioCodec'] as String?,
      audioBitrateKbps: map['audioBitrateKbps'] as int?,
      sampleRateHz: map['sampleRateHz'] as int?,
      channelCount: map['channelCount'] as int?,
      channelLayout: map['channelLayout'] as String?,
      audioTracks: parsedAudio,
      subtitleTracks: parsedSubs,
      embeddedTags: tags,
      thumbnailPath: map['thumbnailPath'] as String?,
      artworkPath: map['artworkPath'] as String?,
      importDate: DateTime.tryParse(map['importDate'] as String? ?? '') ?? DateTime.now(),
      modifiedAt: DateTime.tryParse(map['modifiedAt'] as String? ?? '') ?? DateTime.now(),
      sourceLocation: MediaSourceLocation.values.firstWhere(
        (s) => s.name == map['sourceLocation'],
        orElse: () => MediaSourceLocation.mediastore,
      ),
      folderName: map['folderName'] as String? ?? 'Storage',
      relativePath: map['relativePath'] as String?,
      availabilityStatus: MediaAvailability.values.firstWhere(
        (a) => a.name == map['availabilityStatus'],
        orElse: () => MediaAvailability.available,
      ),
      isAnalyzed: (map['isAnalyzed'] as int? ?? 0) == 1,
      analyzedSizeBytes: map['analyzedSizeBytes'] as int? ?? 0,
      analyzedModifiedMs: map['analyzedModifiedMs'] as int? ?? 0,
      lastPlaybackPositionMs: map['lastPlaybackPositionMs'] as int? ?? 0,
      lastPlayedAt: map['lastPlayedAt'] != null
          ? DateTime.tryParse(map['lastPlayedAt'] as String)
          : null,
    );
  }
}
