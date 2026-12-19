import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_config.dart';
import '../models/library_models.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import 'database_service.dart';
import 'media_metadata_service.dart';
import 'media_repository.dart';
import 'output_manager.dart';

enum LibrarySortOption {
  dateNewest('Newest First'),
  dateOldest('Oldest First'),
  nameAsc('Name (A-Z)'),
  sizeDesc('Largest First'),
  durationDesc('Longest First');

  final String label;
  const LibrarySortOption(this.label);
}

class AudioLibraryService {
  static final AudioLibraryService _instance = AudioLibraryService._internal();
  factory AudioLibraryService() => _instance;
  AudioLibraryService._internal();

  static const Set<String> audioExtensions = {
    '.mp3',
    '.aac',
    '.m4a',
    '.wav',
    '.flac',
    '.ogg',
    '.opus',
    '.aiff',
    '.aif',
  };

  final Map<String, MediaFile> _probeCache = {};

  /// Loads audio library items combining completed SQLite history and files
  /// present in the active output directory, enriched with playback timestamps.
  Future<List<AudioLibraryItem>> loadLibrary({
    bool probeDetails = false,
  }) async {
    final db = DatabaseService();
    final history = await db.getHistory();
    final recentlyPlayed = await db.getRecentlyPlayedMap();
    final activeDir = await OutputManager().getActiveOutputDirectory();

    final Map<String, AudioLibraryItem> itemsByPath = {};

    // 1. Completed conversions from SQLite
    for (final job in history) {
      if (job.finalOutputPath.isEmpty) continue;
      final f = File(job.finalOutputPath);
      if (!await f.exists()) continue;

      final stat = await f.stat();
      final probed = _probeCache[job.finalOutputPath];
      final ext = p.extension(job.finalOutputPath).replaceAll('.', '').toUpperCase();

      itemsByPath[job.finalOutputPath] = AudioLibraryItem(
        filePath: job.finalOutputPath,
        fileName: p.basename(job.finalOutputPath),
        format: ext.isNotEmpty ? ext : job.format.extension.toUpperCase(),
        codec: probed?.primaryAudioTrack?.codec ?? job.selectedAudioCodec,
        sizeBytes: stat.size,
        durationMs: probed?.duration.inMilliseconds ??
            (job.trimEndMs > job.trimStartMs
                ? job.trimEndMs - job.trimStartMs
                : job.sourceDurationMs),
        sampleRateHz: probed?.primaryAudioTrack?.sampleRate ?? job.sampleRateHz,
        channels: probed?.primaryAudioTrack?.channels ?? job.sourceChannels,
        bitrateKbps: probed?.primaryAudioTrack?.bitrateKbps ?? job.bitrateKbps,
        title: probed?.embeddedTags?.title ?? job.metadata.title,
        artist: probed?.embeddedTags?.artist ?? job.metadata.artist,
        album: probed?.embeddedTags?.album ?? job.metadata.album,
        modifiedAt: job.completedAt ?? stat.modified,
        lastPlayedAt: recentlyPlayed[job.finalOutputPath],
        sourceJobId: job.id,
      );
    }

    // 2. Scan active output directory (including organized subfolders)
    if (await activeDir.exists()) {
      await for (final entity in activeDir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final ext = p.extension(name).toLowerCase();
        if (!audioExtensions.contains(ext)) continue;

        if (itemsByPath.containsKey(entity.path)) continue;

        final stat = await entity.stat();
        MediaFile? probed = _probeCache[entity.path];
        if (probeDetails && probed == null) {
          probed = await MediaMetadataService().analyzeMediaFile(entity.path);
          _probeCache[entity.path] = probed;
        }

        itemsByPath[entity.path] = AudioLibraryItem(
          filePath: entity.path,
          fileName: name,
          format: ext.replaceAll('.', '').toUpperCase(),
          codec: probed?.primaryAudioTrack?.codec ?? '',
          sizeBytes: stat.size,
          durationMs: probed?.duration.inMilliseconds ?? 0,
          sampleRateHz: probed?.primaryAudioTrack?.sampleRate ?? 0,
          channels: probed?.primaryAudioTrack?.channels ?? 0,
          bitrateKbps: probed?.primaryAudioTrack?.bitrateKbps ?? 0,
          title: probed?.embeddedTags?.title,
          artist: probed?.embeddedTags?.artist,
          album: probed?.embeddedTags?.album,
          modifiedAt: stat.modified,
          lastPlayedAt: recentlyPlayed[entity.path],
        );
      }
    }

    // 3. Merge centralized MediaRepository audio assets (device & SAF audio only; excludes videos)
    for (final asset in MediaRepository().audios) {
      final ref = asset.executableInputRef;
      final canonicalPath = asset.filePath;
      if (itemsByPath.containsKey(ref) ||
          (canonicalPath != null && itemsByPath.containsKey(canonicalPath))) {
        continue;
      }
      final extClean = asset.extension.replaceAll('.', '').toUpperCase();
      itemsByPath[ref] = AudioLibraryItem(
        filePath: ref,
        fileName: asset.displayName,
        format: extClean.isNotEmpty ? extClean : 'AUDIO',
        codec: asset.audioCodec ?? '',
        sizeBytes: asset.sizeBytes,
        durationMs: asset.durationMs,
        sampleRateHz: asset.sampleRateHz ?? 0,
        channels: asset.channelCount ?? 0,
        bitrateKbps: asset.audioBitrateKbps ?? 0,
        title: asset.embeddedTags.title,
        artist: asset.embeddedTags.artist,
        album: asset.embeddedTags.album,
        modifiedAt: asset.modifiedAt,
        lastPlayedAt: asset.lastPlayedAt ?? recentlyPlayed[ref],
      );
    }

    final list = itemsByPath.values.toList();
    list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return list;
  }

  /// Probes detailed codec/metadata info for a single library item.
  Future<AudioLibraryItem> inspectItemDetails(AudioLibraryItem item) async {
    final probed = await MediaMetadataService().analyzeMediaFile(item.filePath);
    _probeCache[item.filePath] = probed;
    final track = probed.primaryAudioTrack;
    return AudioLibraryItem(
      filePath: item.filePath,
      fileName: item.fileName,
      format: item.format,
      codec: track?.codec ?? item.codec,
      sizeBytes: probed.sizeBytes > 0 ? probed.sizeBytes : item.sizeBytes,
      durationMs: probed.duration.inMilliseconds > 0
          ? probed.duration.inMilliseconds
          : item.durationMs,
      sampleRateHz: track?.sampleRate ?? item.sampleRateHz,
      channels: track?.channels ?? item.channels,
      bitrateKbps: track?.bitrateKbps ?? item.bitrateKbps,
      title: probed.embeddedTags?.title ?? item.title,
      artist: probed.embeddedTags?.artist ?? item.artist,
      album: probed.embeddedTags?.album ?? item.album,
      modifiedAt: item.modifiedAt,
      lastPlayedAt: item.lastPlayedAt,
      sourceJobId: item.sourceJobId,
    );
  }

  List<AudioLibraryItem> filterAndSort(
    List<AudioLibraryItem> items, {
    String query = '',
    String formatFilter = 'ALL',
    LibrarySortOption sort = LibrarySortOption.dateNewest,
  }) {
    final q = query.trim().toLowerCase();
    final filtered = items.where((item) {
      final matchesQuery = q.isEmpty ||
          item.fileName.toLowerCase().contains(q) ||
          (item.title?.toLowerCase().contains(q) ?? false) ||
          (item.artist?.toLowerCase().contains(q) ?? false) ||
          (item.album?.toLowerCase().contains(q) ?? false);
      final matchesFmt =
          formatFilter == 'ALL' || item.format.toUpperCase() == formatFilter;
      return matchesQuery && matchesFmt;
    }).toList();

    switch (sort) {
      case LibrarySortOption.dateNewest:
        filtered.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
        break;
      case LibrarySortOption.dateOldest:
        filtered.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
        break;
      case LibrarySortOption.nameAsc:
        filtered.sort(
          (a, b) => a.displayTitle.toLowerCase().compareTo(b.displayTitle.toLowerCase()),
        );
        break;
      case LibrarySortOption.sizeDesc:
        filtered.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        break;
      case LibrarySortOption.durationDesc:
        filtered.sort((a, b) => b.durationMs.compareTo(a.durationMs));
        break;
    }

    return filtered;
  }

  /// Detects duplicate audio files by exact SHA-256 content hash (for matching file sizes)
  /// or normalized base name (e.g. `Track.mp3` & `Track (1).mp3`).
  Future<List<DuplicateAudioGroup>> findDuplicates(
    List<AudioLibraryItem> items,
  ) async {
    final groups = <DuplicateAudioGroup>[];
    final seenPaths = <String>{};

    // 1. Exact content duplicates (group by file size first, then SHA-256)
    final bySize = <int, List<AudioLibraryItem>>{};
    for (final item in items) {
      if (item.sizeBytes > 0) {
        bySize.putIfAbsent(item.sizeBytes, () => []).add(item);
      }
    }

    for (final entry in bySize.entries) {
      if (entry.value.length < 2) continue;
      final byHash = <String, List<AudioLibraryItem>>{};
      for (final item in entry.value) {
        if (item.filePath.startsWith('content://')) continue;
        final path = item.filePath;
        final size = item.sizeBytes;
        final fingerprint = await Isolate.run<String?>(() async {
          final f = File(path);
          if (!await f.exists()) return null;
          // For very large files (>150 MB), hash head + tail 64 KB + size to avoid memory/IO stalls
          if (size > 150 * 1024 * 1024) {
            final raf = await f.open();
            try {
              final head = await raf.read(65536);
              await raf.setPosition((size - 65536).clamp(0, size));
              final tail = await raf.read(65536);
              final combined = BytesBuilder()
                ..add(head)
                ..add(tail);
              return '${size}_${sha256.convert(combined.takeBytes())}';
            } finally {
              await raf.close();
            }
          }
          final digest = await sha256.bind(f.openRead()).first;
          return digest.toString();
        });
        if (fingerprint != null) {
          byHash.putIfAbsent(fingerprint, () => []).add(item);
        }
      }
      for (final hEntry in byHash.entries) {
        if (hEntry.value.length >= 2) {
          groups.add(DuplicateAudioGroup(
            key: 'hash_${hEntry.key}',
            reason: 'Identical file content (exact SHA-256 match)',
            items: hEntry.value,
          ));
          for (final item in hEntry.value) {
            seenPaths.add(item.filePath);
          }
        }
      }
    }

    // 2. Normalized name duplicates (e.g. "Song.mp3" vs "Song (1).mp3")
    final suffixRegex = RegExp(r'\s*\(\d+\)$');
    final byBaseName = <String, List<AudioLibraryItem>>{};
    for (final item in items) {
      if (seenPaths.contains(item.filePath)) continue;
      final rawBase = p.basenameWithoutExtension(item.fileName);
      final normalized =
          rawBase.replaceAll(suffixRegex, '').trim().toLowerCase();
      final key = '$normalized.${item.format.toLowerCase()}';
      byBaseName.putIfAbsent(key, () => []).add(item);
    }

    for (final entry in byBaseName.entries) {
      if (entry.value.length >= 2) {
        groups.add(DuplicateAudioGroup(
          key: 'name_${entry.key}',
          reason: 'Duplicate filename pattern (${entry.key})',
          items: entry.value,
        ));
      }
    }

    return groups;
  }

  /// Safely renames a library file without overwriting existing files.
  Future<String?> renameFile(AudioLibraryItem item, String newBaseName) async {
    if (item.filePath.startsWith('content://')) return null;
    final oldFile = File(item.filePath);
    if (!await oldFile.exists()) return null;

    final dir = p.dirname(item.filePath);
    final ext = p.extension(item.filePath);
    final uniqueName = await OutputManager().resolveUniqueFileName(
      directoryPath: dir,
      baseName: newBaseName,
      extension: ext,
    );
    final newFile = await oldFile.rename(p.join(dir, uniqueName));
    _probeCache.remove(item.filePath);

    if (item.sourceJobId != null) {
      final jobs = await DatabaseService().getAllJobs();
      for (final j in jobs) {
        if (j.id == item.sourceJobId) {
          await DatabaseService().updateJob(
            j.copyWith(finalOutputPath: newFile.path),
          );
          break;
        }
      }
    }
    return newFile.path;
  }

  /// Organizes audio files in [baseDirectory] into subfolders by audio format (`MP3/`, `M4A/`, `FLAC/`, etc.).
  Future<int> organizeByFormat(
    String baseDirectory,
    List<AudioLibraryItem> items,
  ) async {
    int movedCount = 0;
    final db = DatabaseService();
    final jobs = await db.getAllJobs();

    for (final item in items) {
      if (item.filePath.startsWith('content://')) continue;
      final file = File(item.filePath);
      if (!await file.exists()) continue;

      final formatFolder = AudioFormat.fromExtension(item.format).extension.toUpperCase();
      final targetDir = Directory(p.join(baseDirectory, formatFolder));
      if (p.dirname(item.filePath) == targetDir.path) continue;

      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      final uniqueName = await OutputManager().resolveUniqueFileName(
        directoryPath: targetDir.path,
        baseName: p.basenameWithoutExtension(item.fileName),
        extension: p.extension(item.fileName),
      );
      final moved = await file.rename(p.join(targetDir.path, uniqueName));
      _probeCache.remove(item.filePath);
      movedCount++;

      if (item.sourceJobId != null) {
        for (final j in jobs) {
          if (j.id == item.sourceJobId) {
            await db.updateJob(j.copyWith(finalOutputPath: moved.path));
            break;
          }
        }
      }
    }
    return movedCount;
  }

  Future<int> deleteItemsBulk(
    List<AudioLibraryItem> items, {
    bool deleteFilesFromDisk = true,
  }) async {
    if (items.isEmpty) return 0;
    int count = 0;
    final db = DatabaseService();
    final repo = MediaRepository();

    final matchedAssets = <MediaAsset>[];
    final unmatchedItems = <AudioLibraryItem>[];

    for (final item in items) {
      final norm = item.filePath.startsWith('content://')
          ? item.filePath
          : p.normalize(item.filePath);
      final match = repo.audios.where((a) {
        final afp = a.filePath != null ? p.normalize(a.filePath!) : '';
        return a.contentUri == item.filePath ||
            a.executableInputRef == item.filePath ||
            (afp.isNotEmpty && afp == norm);
      }).firstOrNull;
      if (match != null) {
        matchedAssets.add(match);
      } else {
        unmatchedItems.add(item);
      }
    }

    if (matchedAssets.isNotEmpty) {
      final res = await repo.deleteAssets(
        matchedAssets,
        scope: deleteFilesFromDisk
            ? DeleteScope.physicalFile
            : DeleteScope.libraryIndexOnly,
      );
      count += res.removedCount;
    }

    for (final item in unmatchedItems) {
      if (deleteFilesFromDisk && !item.filePath.startsWith('content://')) {
        try {
          final f = File(item.filePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      _probeCache.remove(item.filePath);
      await db.deleteJobsByOutputPath(item.filePath);
      await db.removePlaybackRecord(item.filePath);
      if (item.sourceJobId != null) {
        await db.deleteJob(item.sourceJobId!);
      }
      count++;
    }
    return count;
  }
}
