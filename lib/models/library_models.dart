class AudioLibraryItem {
  final String filePath;
  final String fileName;
  final String format;
  final String codec;
  final int sizeBytes;
  final int durationMs;
  final int sampleRateHz;
  final int channels;
  final int bitrateKbps;
  final String? title;
  final String? artist;
  final String? album;
  final DateTime modifiedAt;
  final DateTime? lastPlayedAt;
  final String? sourceJobId;

  const AudioLibraryItem({
    required this.filePath,
    required this.fileName,
    required this.format,
    this.codec = '',
    required this.sizeBytes,
    this.durationMs = 0,
    this.sampleRateHz = 0,
    this.channels = 0,
    this.bitrateKbps = 0,
    this.title,
    this.artist,
    this.album,
    required this.modifiedAt,
    this.lastPlayedAt,
    this.sourceJobId,
  });

  String get displayTitle =>
      (title != null && title!.trim().isNotEmpty) ? title!.trim() : fileName;

  String get formattedDuration {
    if (durationMs <= 0) return '--:--';
    final d = Duration(milliseconds: durationMs);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }
}

class AudioPlaylist {
  final int id;
  final String name;
  final DateTime createdAt;
  final List<PlaylistTrack> tracks;

  const AudioPlaylist({
    required this.id,
    required this.name,
    required this.createdAt,
    this.tracks = const [],
  });
}

class PlaylistTrack {
  final int id;
  final String playlistName;
  final String filePath;
  final String title;
  final String artist;
  final int durationMs;
  final DateTime addedAt;

  const PlaylistTrack({
    required this.id,
    required this.playlistName,
    required this.filePath,
    required this.title,
    required this.artist,
    required this.durationMs,
    required this.addedAt,
  });
}

class DuplicateAudioGroup {
  final String key;
  final String reason;
  final List<AudioLibraryItem> items;

  const DuplicateAudioGroup({
    required this.key,
    required this.reason,
    required this.items,
  });
}
