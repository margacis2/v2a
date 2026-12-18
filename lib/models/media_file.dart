import 'conversion_job.dart';
import 'media_asset.dart';

class AudioTrackInfo {
  final int index; // Container stream index
  final int audioStreamIndex; // Relative 0-based audio stream index (0:a:N)
  final String codec;
  final String? language;
  final String? title;
  final int channels;
  final String? channelLayout;
  final int sampleRate;
  final int bitrateKbps;
  final bool isDefault;

  AudioTrackInfo({
    required this.index,
    this.audioStreamIndex = 0,
    required this.codec,
    this.language,
    this.title,
    this.channels = 2,
    this.channelLayout,
    this.sampleRate = 44100,
    this.bitrateKbps = 0,
    this.isDefault = false,
  });

  String get displayName {
    final parts = <String>[];
    parts.add('Track ${audioStreamIndex + 1}');
    if (language != null && language!.isNotEmpty && language != 'und') {
      parts.add('— ${language!.toUpperCase()}');
    }
    if (title != null && title!.isNotEmpty) {
      parts.add('— "$title"');
    }
    parts.add('— ${codec.toUpperCase()}');
    final layout = channelLayout != null && channelLayout!.isNotEmpty
        ? channelLayout!
        : (channels == 1 ? 'Mono' : channels == 2 ? 'Stereo' : '${channels}ch');
    parts.add('— $layout');
    if (sampleRate > 0) {
      parts.add('— ${(sampleRate / 1000).toStringAsFixed(1)} kHz');
    }
    if (bitrateKbps > 0) {
      parts.add('— $bitrateKbps kbps');
    }
    if (isDefault) {
      parts.add('(Default)');
    }
    return parts.join(' ');
  }

  bool get isLossless {
    final c = codec.toLowerCase();
    return c.contains('flac') ||
        c.contains('pcm') ||
        c.contains('wav') ||
        c.contains('alac') ||
        c.contains('aiff');
  }

  Map<String, dynamic> toMap() {
    return {
      'index': index,
      'audioStreamIndex': audioStreamIndex,
      'codec': codec,
      'language': language,
      'title': title,
      'channels': channels,
      'channelLayout': channelLayout,
      'sampleRate': sampleRate,
      'bitrateKbps': bitrateKbps,
      'isDefault': isDefault ? 1 : 0,
    };
  }

  factory AudioTrackInfo.fromMap(Map<String, dynamic> map) {
    return AudioTrackInfo(
      index: map['index'] as int? ?? 0,
      audioStreamIndex:
          map['audioStreamIndex'] as int? ?? (map['index'] as int? ?? 0),
      codec: map['codec'] as String? ?? 'unknown',
      language: map['language'] as String?,
      title: map['title'] as String?,
      channels: map['channels'] as int? ?? 2,
      channelLayout: map['channelLayout'] as String?,
      sampleRate: map['sampleRate'] as int? ?? 44100,
      bitrateKbps: map['bitrateKbps'] as int? ?? 0,
      isDefault: (map['isDefault'] as int? ?? 0) == 1,
    );
  }
}

class MediaFile {
  final String path;
  final String? contentUri;
  final String fileName;
  final int sizeBytes;
  final Duration duration;
  final String extension;
  final int? videoWidth;
  final int? videoHeight;
  final String? videoCodec;
  final double? frameRate;
  final int? videoBitrateKbps;
  final String? containerFormat;
  final List<AudioTrackInfo> audioTracks;
  final List<SubtitleTrackInfo> subtitleTracks;
  final AudioMetadataTags? embeddedTags;
  final String? thumbnailPath;
  final bool isCorrupted;
  final String? validationError;

  MediaFile({
    required this.path,
    this.contentUri,
    required this.fileName,
    required this.sizeBytes,
    required this.duration,
    required this.extension,
    this.videoWidth,
    this.videoHeight,
    this.videoCodec,
    this.frameRate,
    this.videoBitrateKbps,
    this.containerFormat,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.embeddedTags,
    this.thumbnailPath,
    this.isCorrupted = false,
    this.validationError,
  });

  String get preferredUriOrPath =>
      (contentUri != null && contentUri!.isNotEmpty) ? contentUri! : path;

  bool get hasAudio => audioTracks.isNotEmpty;
  bool get hasVideo => videoCodec != null && videoCodec!.isNotEmpty;
  bool get hasMultipleAudioTracks => audioTracks.length > 1;
  bool get hasSubtitles => subtitleTracks.isNotEmpty;

  AudioTrackInfo? get primaryAudioTrack =>
      audioTracks.isNotEmpty ? audioTracks.first : null;

  AudioTrackInfo? trackBySelection({
    int? audioStreamIndex,
    int? containerIndex,
  }) {
    if (audioTracks.isEmpty) return null;
    if (audioStreamIndex != null) {
      for (final t in audioTracks) {
        if (t.audioStreamIndex == audioStreamIndex) return t;
      }
    }
    if (containerIndex != null) {
      for (final t in audioTracks) {
        if (t.index == containerIndex) return t;
      }
    }
    return audioTracks.first;
  }

  String get formattedDuration {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  String get resolutionString {
    if (videoWidth != null && videoHeight != null && videoWidth! > 0 && videoHeight! > 0) {
      return '${videoWidth}x$videoHeight';
    }
    return '';
  }

  MediaFile copyWith({
    String? contentUri,
    double? frameRate,
    int? videoBitrateKbps,
    String? containerFormat,
    String? thumbnailPath,
    List<AudioTrackInfo>? audioTracks,
    List<SubtitleTrackInfo>? subtitleTracks,
    AudioMetadataTags? embeddedTags,
    bool? isCorrupted,
    String? validationError,
  }) {
    return MediaFile(
      path: path,
      contentUri: contentUri ?? this.contentUri,
      fileName: fileName,
      sizeBytes: sizeBytes,
      duration: duration,
      extension: extension,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      videoCodec: videoCodec,
      frameRate: frameRate ?? this.frameRate,
      videoBitrateKbps: videoBitrateKbps ?? this.videoBitrateKbps,
      containerFormat: containerFormat ?? this.containerFormat,
      audioTracks: audioTracks ?? this.audioTracks,
      subtitleTracks: subtitleTracks ?? this.subtitleTracks,
      embeddedTags: embeddedTags ?? this.embeddedTags,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      isCorrupted: isCorrupted ?? this.isCorrupted,
      validationError: validationError ?? this.validationError,
    );
  }
}
