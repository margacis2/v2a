import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import 'android_integration_service.dart';
import 'database_service.dart';
import 'media_metadata_service.dart';
import 'media_storage_bridge.dart';
import 'output_manager.dart';

enum MediaLibrarySort {
  modifiedDesc('Newest First'),
  modifiedAsc('Oldest First'),
  nameAsc('Name (A-Z)'),
  sizeDesc('Largest First'),
  durationDesc('Longest First');

  final String label;
  const MediaLibrarySort(this.label);
}

/// Centralized MediaRepository & MediaLibrary managing:
/// - MediaScanner (paginated Android MediaStore + V2A outputs sync)
/// - MediaAnalyzer (FFprobe analysis with SQLite caching & change invalidation)
/// - MediaImportManager (SAF document import, Share/Open-With intents, deduplication)
/// - MediaMetadataRepository (tag & playback-position persistence)
/// - Shared persistent selection across Video, Audio, Convert, Edit & Metadata.
class MediaRepository extends ChangeNotifier {
  static final MediaRepository _instance = MediaRepository._internal();
  factory MediaRepository() => _instance;
  MediaRepository._internal();

  final DatabaseService _db = DatabaseService();
  final MediaStorageBridge _bridge = MediaStorageBridge();
  final MediaMetadataService _analyzer = MediaMetadataService();

  bool _initialized = false;
  bool get isInitialized => _initialized;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  String? _lastScanError;
  String? get lastScanError => _lastScanError;

  MediaPermissionStatus _permissionStatus = MediaPermissionStatus(
    sdkInt: 33,
    videoGranted: Platform.isAndroid ? false : true,
    audioGranted: Platform.isAndroid ? false : true,
    partialVisualGranted: false,
    hasAnyVisualAccess: Platform.isAndroid ? false : true,
    hasAnyMediaAccess: Platform.isAndroid ? false : true,
    isFullAccess: Platform.isAndroid ? false : true,
    isPartialAccess: false,
    shouldShowRationale: false,
    hasAskedBefore: false,
    permanentlyDenied: false,
    state: Platform.isAndroid
        ? MediaPermissionState.denied
        : MediaPermissionState.granted,
  );
  MediaPermissionStatus get permissionStatus => _permissionStatus;

  List<MediaAsset> _assets = [];
  List<MediaAsset> get allAssets => List.unmodifiable(_assets);
  List<MediaAsset> get videos =>
      _assets.where((a) => a.category == MediaCategory.video).toList();
  List<MediaAsset> get audios =>
      _assets.where((a) => a.category == MediaCategory.audio).toList();
  List<MediaAsset> get recentMedia {
    final sorted = List<MediaAsset>.from(_assets)
      ..sort((a, b) {
        final aTime = a.lastPlayedAt ?? a.importDate;
        final bTime = b.lastPlayedAt ?? b.importDate;
        return bTime.compareTo(aTime);
      });
    return sorted.take(30).toList();
  }

  List<MediaFolderGroup> _folders = [];
  List<MediaFolderGroup> get folders => List.unmodifiable(_folders);

  String? _activeAssetId;
  String? get activeAssetId => _activeAssetId;
  MediaAsset? get activeAsset {
    if (_activeAssetId == null) return null;
    for (final a in _assets) {
      if (a.id == _activeAssetId) return a;
    }
    return null;
  }

  final Set<String> _selectedAssetIds = {};
  Set<String> get selectedAssetIds => Set.unmodifiable(_selectedAssetIds);
  List<MediaAsset> get selectedAssets =>
      _assets.where((a) => _selectedAssetIds.contains(a.id)).toList();

  final Map<String, Future<MediaAsset>> _inflightAnalyses = {};
  final Set<String> _inflightThumbnails = {};

  Future<void> init({bool autoScanIfPermitted = true}) async {
    if (_initialized) return;
    _assets = await _db.queryMediaAssets();
    final sel = await _db.loadSharedSelection();
    _activeAssetId = sel.activeAssetId;
    _selectedAssetIds
      ..clear()
      ..addAll(sel.selectedIds);
    await refreshPermissionStatus();
    _initialized = true;
    notifyListeners();

    if (autoScanIfPermitted && _permissionStatus.hasAnyMediaAccess) {
      unawaited(syncDeviceAndOutputLibraries());
    } else {
      unawaited(_scanLocalOutputsAndHistory());
    }
  }

  Future<MediaPermissionStatus> refreshPermissionStatus() async {
    _permissionStatus = await _bridge.checkMediaPermissions();
    notifyListeners();
    return _permissionStatus;
  }

  Future<MediaPermissionStatus> requestMediaPermissions({
    bool includeNotifications = false,
  }) async {
    _permissionStatus = await _bridge.requestMediaPermissions(
      includeNotifications: includeNotifications,
    );
    notifyListeners();
    if (_permissionStatus.hasAnyMediaAccess) {
      await syncDeviceAndOutputLibraries();
    }
    return _permissionStatus;
  }

  Future<void> openPermissionSettings() => _bridge.openAppSettings();

  /// Synchronizes device MediaStore (when permitted), local V2A outputs, and completed SQLite jobs.
  Future<void> syncDeviceAndOutputLibraries({bool validateExisting = false}) async {
    if (_isScanning) return;
    _isScanning = true;
    _lastScanError = null;
    notifyListeners();

    try {
      await refreshPermissionStatus();
      if (!kIsWeb && Platform.isAndroid && _permissionStatus.hasAnyMediaAccess) {
        await _scanMediaStorePaginated();
        _folders = await _bridge.queryMediaFolders();
      }
      await _scanLocalOutputsAndHistory();
      if (validateExisting) {
        await revalidateAllAvailability();
      }
      _assets = await _db.queryMediaAssets();
      if (_folders.isEmpty) {
        _folders = _computeDerivedFolders(_assets);
      }
    } catch (e) {
      _lastScanError = 'Scan error: $e';
      debugPrint('[MediaRepository] Scan error: $e');
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  Future<void> _scanMediaStorePaginated() async {
    const int pageSize = 120;
    final existingById = {for (final a in _assets) a.id: a};
    final batchUpsert = <MediaAsset>[];

    for (final cat in ['video', 'audio']) {
      if (cat == 'video' && !_permissionStatus.hasAnyVisualAccess) continue;
      if (cat == 'audio' && !_permissionStatus.audioGranted) continue;

      int offset = 0;
      while (true) {
        final rows = await _bridge.queryMediaStore(
          category: cat,
          offset: offset,
          limit: pageSize,
        );
        if (rows.isEmpty) break;

        for (final row in rows) {
          final mapped = _assetFromMediaStoreRow(row, existingById);
          if (mapped != null) batchUpsert.add(mapped);
        }

        if (batchUpsert.length >= 80) {
          await _db.upsertMediaAssetsBatch(batchUpsert);
          batchUpsert.clear();
        }
        if (rows.length < pageSize) break;
        offset += pageSize;
        // Cap single full sync pass at 1500 items per category for responsive RAM/battery usage
        if (offset >= 1500) break;
      }
    }

    if (batchUpsert.isNotEmpty) {
      await _db.upsertMediaAssetsBatch(batchUpsert);
    }
  }

  MediaAsset? _assetFromMediaStoreRow(
    Map<String, dynamic> row,
    Map<String, MediaAsset> existingById,
  ) {
    final uri = row['contentUri'] as String? ?? '';
    if (uri.isEmpty) return null;
    final msId = (row['mediaStoreId'] as num?)?.toInt();
    final filePath = row['filePath'] as String?;
    final id = MediaAsset.computeCanonicalId(
      contentUri: uri,
      filePath: filePath,
      mediaStoreId: msId,
    );

    final displayName = row['displayName'] as String? ?? 'media';
    final ext = p.extension(displayName).toLowerCase();
    final category = row['category'] == 'video'
        ? MediaCategory.video
        : MediaCategory.audio;
    final sizeBytes = (row['sizeBytes'] as num?)?.toInt() ?? 0;
    final durationMs = (row['durationMs'] as num?)?.toInt() ?? 0;
    final modSec = (row['dateModifiedSec'] as num?)?.toInt() ?? 0;
    final addSec = (row['dateAddedSec'] as num?)?.toInt() ?? modSec;
    final width = (row['width'] as num?)?.toInt();
    final height = (row['height'] as num?)?.toInt();
    final folderName = row['folderName'] as String? ?? 'Storage';
    final relPath = row['relativePath'] as String?;
    final artist = row['artist'] as String?;
    final album = row['album'] as String?;

    final existing = existingById[id];
    final modDt = modSec > 0
        ? DateTime.fromMillisecondsSinceEpoch(modSec * 1000)
        : (existing?.modifiedAt ?? DateTime.now());
    final impDt = addSec > 0
        ? DateTime.fromMillisecondsSinceEpoch(addSec * 1000)
        : (existing?.importDate ?? DateTime.now());

    // Preserve previous deep FFprobe analysis unless size or modified date changed
    final unchanged = existing != null &&
        existing.isAnalyzed &&
        existing.analyzedSizeBytes == sizeBytes &&
        (existing.analyzedModifiedMs - modDt.millisecondsSinceEpoch).abs() <= 2000;

    final existingTags = existing?.embeddedTags ?? const AudioMetadataTags();
    final mergedTags = existingTags.copyWith(
      artist: (existingTags.artist == null || existingTags.artist!.isEmpty) &&
              artist != null &&
              artist != '<unknown>'
          ? artist
          : null,
      album: (existingTags.album == null || existingTags.album!.isEmpty) &&
              album != null &&
              album != '<unknown>'
          ? album
          : null,
    );

    return MediaAsset(
      id: id,
      contentUri: uri,
      filePath: filePath ?? existing?.filePath,
      mediaStoreId: msId ?? existing?.mediaStoreId,
      originalFileName: displayName,
      displayName: displayName,
      mimeType: row['mimeType'] as String? ??
          (category == MediaCategory.video ? 'video/*' : 'audio/*'),
      extension: ext,
      category: category,
      durationMs: durationMs > 0 ? durationMs : (existing?.durationMs ?? 0),
      sizeBytes: sizeBytes > 0 ? sizeBytes : (existing?.sizeBytes ?? 0),
      videoWidth: (width != null && width > 0) ? width : existing?.videoWidth,
      videoHeight: (height != null && height > 0) ? height : existing?.videoHeight,
      videoCodec: existing?.videoCodec,
      frameRate: existing?.frameRate,
      videoBitrateKbps: existing?.videoBitrateKbps,
      containerFormat: existing?.containerFormat,
      audioCodec: existing?.audioCodec,
      audioBitrateKbps: existing?.audioBitrateKbps,
      sampleRateHz: existing?.sampleRateHz,
      channelCount: existing?.channelCount,
      channelLayout: existing?.channelLayout,
      audioTracks: existing?.audioTracks ?? const [],
      subtitleTracks: existing?.subtitleTracks ?? const [],
      embeddedTags: mergedTags,
      thumbnailPath: existing?.thumbnailPath,
      artworkPath: existing?.artworkPath,
      importDate: existing?.importDate ?? impDt,
      modifiedAt: modDt,
      sourceLocation: existing?.sourceLocation ?? MediaSourceLocation.mediastore,
      folderName: folderName,
      relativePath: relPath ?? existing?.relativePath,
      availabilityStatus: MediaAvailability.available,
      isAnalyzed: unchanged ? true : (existing?.isAnalyzed ?? false),
      analyzedSizeBytes: unchanged ? existing.analyzedSizeBytes : 0,
      analyzedModifiedMs: unchanged ? existing.analyzedModifiedMs : 0,
      lastPlaybackPositionMs: existing?.lastPlaybackPositionMs ?? 0,
      lastPlayedAt: existing?.lastPlayedAt,
    );
  }

  Future<void> _scanLocalOutputsAndHistory() async {
    final existingByPath = <String, MediaAsset>{};
    for (final a in _assets) {
      if (a.filePath != null && a.filePath!.isNotEmpty) {
        existingByPath[p.normalize(a.filePath!)] = a;
      }
      existingByPath[a.contentUri] = a;
    }

    final toUpsert = <MediaAsset>[];

    // 1. Register completed jobs from SQLite that exist on disk
    final jobs = await _db.getHistory();
    for (final job in jobs) {
      if (job.finalOutputPath.isEmpty) continue;
      final norm = p.normalize(job.finalOutputPath);
      if (existingByPath.containsKey(norm)) continue;
      final f = File(job.finalOutputPath);
      if (!await f.exists()) continue;
      final stat = await f.stat();
      final ext = p.extension(f.path).toLowerCase();
      final id = MediaAsset.computeCanonicalId(filePath: f.path);
      final asset = MediaAsset(
        id: id,
        contentUri: f.path,
        filePath: f.path,
        originalFileName: p.basename(f.path),
        displayName: p.basename(f.path),
        mimeType: 'audio/${ext.replaceAll('.', '')}',
        extension: ext,
        category: MediaCategory.audio,
        durationMs: job.trimEndMs > job.trimStartMs
            ? (job.trimEndMs - job.trimStartMs)
            : job.sourceDurationMs,
        sizeBytes: stat.size,
        audioCodec: job.selectedAudioCodec.isNotEmpty
            ? job.selectedAudioCodec
            : job.format.extension,
        audioBitrateKbps: job.bitrateKbps,
        sampleRateHz: job.sampleRateHz > 0 ? job.sampleRateHz : job.sourceSampleRateHz,
        channelCount: job.sourceChannels,
        embeddedTags: job.metadata,
        importDate: job.completedAt ?? stat.modified,
        modifiedAt: stat.modified,
        sourceLocation: MediaSourceLocation.converted,
        folderName: 'V2A',
        relativePath: p.dirname(f.path),
        availabilityStatus: MediaAvailability.available,
      );
      existingByPath[norm] = asset;
      toUpsert.add(asset);
    }

    // 2. Scan active output folder (e.g., V2A Audio folder)
    try {
      final outDir = await OutputManager().getActiveOutputDirectory();
      if (await outDir.exists()) {
        await for (final entity in outDir.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (name.startsWith('.')) continue;
          final extClean = p.extension(name).toLowerCase().replaceAll('.', '');
          if (!MediaAsset.audioExtensions.contains(extClean) &&
              !MediaAsset.videoExtensions.contains(extClean)) {
            continue;
          }
          final norm = p.normalize(entity.path);
          if (existingByPath.containsKey(norm)) continue;
          final stat = await entity.stat();
          final isVideo = MediaAsset.videoExtensions.contains(extClean);
          final id = MediaAsset.computeCanonicalId(filePath: entity.path);
          final asset = MediaAsset(
            id: id,
            contentUri: entity.path,
            filePath: entity.path,
            originalFileName: name,
            displayName: name,
            mimeType: isVideo ? 'video/$extClean' : 'audio/$extClean',
            extension: '.$extClean',
            category: isVideo ? MediaCategory.video : MediaCategory.audio,
            sizeBytes: stat.size,
            importDate: stat.modified,
            modifiedAt: stat.modified,
            sourceLocation: MediaSourceLocation.converted,
            folderName: 'V2A',
            relativePath: p.dirname(entity.path),
            availabilityStatus: MediaAvailability.available,
          );
          existingByPath[norm] = asset;
          toUpsert.add(asset);
        }
      }
    } catch (_) {}

    if (toUpsert.isNotEmpty) {
      await _db.upsertMediaAssetsBatch(toUpsert);
    }
  }

  List<MediaFolderGroup> _computeDerivedFolders(List<MediaAsset> source) {
    final map = <String, MediaFolderGroup>{};
    for (final a in source) {
      final key = a.folderName.isEmpty ? 'Storage' : a.folderName;
      final prev = map[key];
      final vCount = (prev?.videoCount ?? 0) + (a.isVideo ? 1 : 0);
      final aCount = (prev?.audioCount ?? 0) + (a.isAudio ? 1 : 0);
      final latest = prev == null || a.modifiedAt.isAfter(prev.latestModifiedAt)
          ? a.modifiedAt
          : prev.latestModifiedAt;
      map[key] = MediaFolderGroup(
        name: key,
        bucketId: key,
        relativePath: a.relativePath ?? prev?.relativePath ?? '',
        videoCount: vCount,
        audioCount: aCount,
        totalCount: vCount + aCount,
        latestModifiedAt: latest,
      );
    }
    return map.values.toList()..sort((a, b) => b.totalCount.compareTo(a.totalCount));
  }

  /// Lazily generates and persists a cached thumbnail for [asset] without blocking scrolling.
  Future<String?> ensureThumbnail(MediaAsset asset) async {
    if (asset.thumbnailPath != null && File(asset.thumbnailPath!).existsSync()) {
      return asset.thumbnailPath;
    }
    if (_inflightThumbnails.contains(asset.id)) return asset.thumbnailPath;
    _inflightThumbnails.add(asset.id);
    try {
      String? thumb;
      if (!kIsWeb && Platform.isAndroid && asset.contentUri.startsWith('content://')) {
        thumb = await _bridge.getOrCreateThumbnail(
          uri: asset.contentUri,
          isVideo: asset.isVideo,
          modifiedSec: asset.modifiedAt.millisecondsSinceEpoch ~/ 1000,
        );
      }
      if (thumb == null && asset.isVideo) {
        thumb = await _analyzer.generateThumbnail(asset.executableInputRef);
      }
      if (thumb != null && thumb.isNotEmpty) {
        final updated = asset.isVideo
            ? asset.copyWith(thumbnailPath: thumb)
            : asset.copyWith(thumbnailPath: thumb, artworkPath: thumb);
        _replaceInMemory(updated);
        await _db.upsertMediaAsset(updated);
        notifyListeners();
        return thumb;
      }
    } catch (_) {
    } finally {
      _inflightThumbnails.remove(asset.id);
    }
    return null;
  }

  /// Automatically analyzes [asset] with FFprobe, caching results in SQLite
  /// and invalidating automatically when size or modified timestamp changes.
  Future<MediaAsset> analyzeAsset(
    MediaAsset asset, {
    bool force = false,
  }) async {
    if (!force && !asset.needsReanalysis) {
      return asset;
    }
    final existingFuture = _inflightAnalyses[asset.id];
    if (existingFuture != null) return existingFuture;

    final future = _runAnalysisInternal(asset);
    _inflightAnalyses[asset.id] = future;
    try {
      return await future;
    } finally {
      _inflightAnalyses.remove(asset.id);
    }
  }

  Future<MediaAsset> _runAnalysisInternal(MediaAsset asset) async {
    final availability = await _bridge.checkUriAvailability(
      asset.contentUri.isNotEmpty ? asset.contentUri : (asset.filePath ?? ''),
    );
    if (availability != MediaAvailability.available) {
      final flagged = asset.copyWith(availabilityStatus: availability);
      _replaceInMemory(flagged);
      await _db.updateMediaAvailability(asset.id, availability);
      notifyListeners();
      return flagged;
    }

    final probed = await _analyzer.analyzeMediaFile(
      asset.executableInputRef,
      knownFileName: asset.displayName,
      knownSizeBytes: asset.sizeBytes,
    );

    final primaryAudio = probed.primaryAudioTrack;
    final analyzed = asset.copyWith(
      durationMs: probed.duration.inMilliseconds > 0
          ? probed.duration.inMilliseconds
          : asset.durationMs,
      sizeBytes: probed.sizeBytes > 0 ? probed.sizeBytes : asset.sizeBytes,
      videoWidth: probed.videoWidth ?? asset.videoWidth,
      videoHeight: probed.videoHeight ?? asset.videoHeight,
      videoCodec: probed.videoCodec ?? asset.videoCodec,
      frameRate: probed.frameRate ?? asset.frameRate,
      videoBitrateKbps: probed.videoBitrateKbps ?? asset.videoBitrateKbps,
      containerFormat: probed.containerFormat ?? asset.containerFormat,
      audioCodec: primaryAudio?.codec ?? asset.audioCodec,
      audioBitrateKbps: primaryAudio?.bitrateKbps ?? asset.audioBitrateKbps,
      sampleRateHz: primaryAudio?.sampleRate ?? asset.sampleRateHz,
      channelCount: primaryAudio?.channels ?? asset.channelCount,
      channelLayout: primaryAudio?.channelLayout ?? asset.channelLayout,
      audioTracks: probed.audioTracks,
      subtitleTracks: probed.subtitleTracks,
      embeddedTags: probed.embeddedTags ?? asset.embeddedTags,
      thumbnailPath: probed.thumbnailPath ?? asset.thumbnailPath,
      availabilityStatus: probed.isCorrupted
          ? MediaAvailability.missing
          : MediaAvailability.available,
      isAnalyzed: !probed.isCorrupted,
      analyzedSizeBytes:
          probed.sizeBytes > 0 ? probed.sizeBytes : asset.sizeBytes,
      analyzedModifiedMs: asset.modifiedAt.millisecondsSinceEpoch,
    );

    _replaceInMemory(analyzed);
    await _db.upsertMediaAsset(analyzed);
    notifyListeners();
    return analyzed;
  }

  /// Imports user-selected documents via Android SAF (`ACTION_OPEN_DOCUMENT`)
  /// with deduplication, persistent URI grant, automatic analysis, and shared selection.
  Future<List<MediaAsset>> importViaSaf({
    bool allowMultiple = true,
    List<String> mimeTypes = const ['video/*', 'audio/*'],
    bool selectImported = true,
  }) async {
    final picked = await _bridge.pickDocumentsSaf(
      allowMultiple: allowMultiple,
      mimeTypes: mimeTypes,
    );
    if (picked.isEmpty) return const [];

    final imported = <MediaAsset>[];
    for (final doc in picked) {
      final asset = await importUriOrPath(
        contentUri: doc.contentUri,
        filePath: doc.filePath,
        displayName: doc.displayName,
        mimeType: doc.mimeType,
        sizeBytes: doc.sizeBytes,
        durationMs: doc.durationMs,
        sourceLocation: MediaSourceLocation.saf,
        analyzeNow: true,
      );
      if (asset != null) imported.add(asset);
    }

    if (selectImported && imported.isNotEmpty) {
      await setActiveAsset(imported.first, alsoSelectBatch: imported.map((a) => a.id).toList());
    }
    return imported;
  }

  Future<List<MediaAsset>> importIncomingMediaItems(
    List<IncomingSharedMediaItem> items,
  ) async {
    final imported = <MediaAsset>[];
    for (final item in items) {
      final asset = await importUriOrPath(
        contentUri: item.contentUri,
        filePath: item.filePath,
        displayName: item.displayName,
        mimeType: item.mimeType,
        sizeBytes: item.sizeBytes,
        sourceLocation: MediaSourceLocation.shared,
        analyzeNow: true,
      );
      if (asset != null) imported.add(asset);
    }
    if (imported.isNotEmpty) {
      await setActiveAsset(imported.first, alsoSelectBatch: imported.map((a) => a.id).toList());
    }
    return imported;
  }

  Future<MediaAsset?> importUriOrPath({
    required String contentUri,
    String? filePath,
    String? displayName,
    String? mimeType,
    int sizeBytes = 0,
    int durationMs = 0,
    MediaSourceLocation sourceLocation = MediaSourceLocation.filesystem,
    bool analyzeNow = true,
  }) async {
    final canonicalUri = contentUri.isNotEmpty ? contentUri : (filePath ?? '');
    if (canonicalUri.isEmpty) return null;

    // 1. Deduplicate by URI or canonical path in SQLite & memory
    final id = MediaAsset.computeCanonicalId(
      contentUri: canonicalUri,
      filePath: filePath,
    );
    MediaAsset? existing =
        await _db.getMediaAssetById(id) ??
        await _db.findMediaAssetByUriOrPath(canonicalUri);
    if (existing != null) {
      final refreshed = existing.copyWith(
        availabilityStatus: MediaAvailability.available,
      );
      final finalAsset = analyzeNow ? await analyzeAsset(refreshed) : refreshed;
      _replaceInMemory(finalAsset);
      notifyListeners();
      return finalAsset;
    }

    final name = displayName ?? p.basename(filePath ?? canonicalUri);
    final ext = p.extension(name).toLowerCase();
    final extClean = ext.replaceAll('.', '');
    final isVideo = (mimeType ?? '').startsWith('video/') ||
        MediaAsset.videoExtensions.contains(extClean);

    int actualSize = sizeBytes;
    DateTime modifiedAt = DateTime.now();
    if (filePath != null && !filePath.startsWith('content://')) {
      try {
        final stat = await File(filePath).stat();
        actualSize = stat.size;
        modifiedAt = stat.modified;
      } catch (_) {}
    }

    final initial = MediaAsset(
      id: id,
      contentUri: canonicalUri,
      filePath: filePath,
      originalFileName: name,
      displayName: name,
      mimeType: mimeType ?? (isVideo ? 'video/$extClean' : 'audio/$extClean'),
      extension: ext,
      category: isVideo ? MediaCategory.video : MediaCategory.audio,
      durationMs: durationMs,
      sizeBytes: actualSize,
      importDate: DateTime.now(),
      modifiedAt: modifiedAt,
      sourceLocation: sourceLocation,
      folderName: sourceLocation == MediaSourceLocation.saf
          ? 'Imported'
          : (filePath != null && !filePath.startsWith('content://')
              ? p.basename(p.dirname(filePath))
              : 'Shared'),
      relativePath: filePath != null && !filePath.startsWith('content://')
          ? p.dirname(filePath)
          : null,
      availabilityStatus: MediaAvailability.available,
    );

    await _db.upsertMediaAsset(initial);
    _replaceInMemory(initial);
    notifyListeners();

    if (analyzeNow) {
      return await analyzeAsset(initial, force: true);
    }
    return initial;
  }

  /// Registers a newly created conversion or editor output into the Audio Library.
  Future<MediaAsset?> registerGeneratedOutput(
    String outputPath, {
    String? contentUriOverride,
    MediaSourceLocation sourceLocation = MediaSourceLocation.converted,
  }) async {
    final asset = await importUriOrPath(
      contentUri: contentUriOverride ?? outputPath,
      filePath: outputPath.startsWith('content://') ? null : outputPath,
      displayName: p.basename(outputPath),
      sourceLocation: sourceLocation,
      analyzeNow: true,
    );
    _folders = _computeDerivedFolders(_assets);
    notifyListeners();
    return asset;
  }

  /// Shared persistent selection shared across Convert, Edit, Metadata, and Players.
  Future<void> setActiveAsset(
    MediaAsset? asset, {
    List<String>? alsoSelectBatch,
  }) async {
    _activeAssetId = asset?.id;
    if (alsoSelectBatch != null) {
      _selectedAssetIds
        ..clear()
        ..addAll(alsoSelectBatch);
    } else if (asset != null && !_selectedAssetIds.contains(asset.id)) {
      _selectedAssetIds.add(asset.id);
    }
    await _db.saveSharedSelection(
      activeAssetId: _activeAssetId,
      selectedAssetIds: _selectedAssetIds.toList(),
    );
    notifyListeners();
  }

  Future<void> toggleSelection(String assetId) async {
    if (_selectedAssetIds.contains(assetId)) {
      _selectedAssetIds.remove(assetId);
      if (_activeAssetId == assetId) {
        _activeAssetId = _selectedAssetIds.isNotEmpty ? _selectedAssetIds.first : null;
      }
    } else {
      _selectedAssetIds.add(assetId);
      _activeAssetId ??= assetId;
    }
    await _db.saveSharedSelection(
      activeAssetId: _activeAssetId,
      selectedAssetIds: _selectedAssetIds.toList(),
    );
    notifyListeners();
  }

  Future<void> selectAllInList(List<MediaAsset> list) async {
    _selectedAssetIds
      ..clear()
      ..addAll(list.map((e) => e.id));
    if (list.isNotEmpty && _activeAssetId == null) {
      _activeAssetId = list.first.id;
    }
    await _db.saveSharedSelection(
      activeAssetId: _activeAssetId,
      selectedAssetIds: _selectedAssetIds.toList(),
    );
    notifyListeners();
  }

  Future<void> clearSelection() async {
    _selectedAssetIds.clear();
    await _db.saveSharedSelection(
      activeAssetId: _activeAssetId,
      selectedAssetIds: const [],
    );
    notifyListeners();
  }

  Future<void> updatePlaybackPosition(String assetId, int positionMs) async {
    for (int i = 0; i < _assets.length; i++) {
      if (_assets[i].id == assetId) {
        _assets[i] = _assets[i].copyWith(
          lastPlaybackPositionMs: positionMs,
          lastPlayedAt: DateTime.now(),
        );
        break;
      }
    }
    await _db.updateMediaPlaybackPosition(assetId, positionMs);
  }

  Future<void> revalidateAllAvailability() async {
    for (int i = 0; i < _assets.length; i++) {
      final a = _assets[i];
      final avail = await _bridge.checkUriAvailability(
        a.contentUri.isNotEmpty ? a.contentUri : (a.filePath ?? ''),
      );
      if (avail != a.availabilityStatus) {
        _assets[i] = a.copyWith(availabilityStatus: avail);
        await _db.updateMediaAvailability(a.id, avail);
      }
    }
    notifyListeners();
  }

  Future<void> removeAsset(String id, {bool deletePhysicalFile = false}) async {
    final target = _assets.where((a) => a.id == id).firstOrNull;
    if (deletePhysicalFile && target?.filePath != null) {
      try {
        final f = File(target!.filePath!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _assets.removeWhere((a) => a.id == id);
    _selectedAssetIds.remove(id);
    if (_activeAssetId == id) {
      _activeAssetId = _selectedAssetIds.isNotEmpty ? _selectedAssetIds.first : null;
    }
    await _db.deleteMediaAsset(id);
    await _db.saveSharedSelection(
      activeAssetId: _activeAssetId,
      selectedAssetIds: _selectedAssetIds.toList(),
    );
    notifyListeners();
  }

  List<MediaAsset> filterAndSort({
    MediaCategory? category,
    String? folderName,
    String query = '',
    MediaLibrarySort sort = MediaLibrarySort.modifiedDesc,
    bool recentOnly = false,
  }) {
    final q = query.trim().toLowerCase();
    var list = _assets.where((a) {
      if (category != null && a.category != category) return false;
      if (folderName != null &&
          folderName.isNotEmpty &&
          folderName != 'ALL' &&
          a.folderName.toLowerCase() != folderName.toLowerCase()) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = '${a.displayName} ${a.originalFileName} ${a.folderName} '
                '${a.embeddedTags.title ?? ''} ${a.embeddedTags.artist ?? ''} '
                '${a.embeddedTags.album ?? ''} ${a.audioCodec ?? ''} ${a.videoCodec ?? ''}'
            .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    if (recentOnly) {
      list.sort((a, b) {
        final aDt = a.lastPlayedAt ?? a.importDate;
        final bDt = b.lastPlayedAt ?? b.importDate;
        return bDt.compareTo(aDt);
      });
      return list;
    }

    switch (sort) {
      case MediaLibrarySort.modifiedDesc:
        list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
        break;
      case MediaLibrarySort.modifiedAsc:
        list.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
        break;
      case MediaLibrarySort.nameAsc:
        list.sort((a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
        break;
      case MediaLibrarySort.sizeDesc:
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        break;
      case MediaLibrarySort.durationDesc:
        list.sort((a, b) => b.durationMs.compareTo(a.durationMs));
        break;
    }
    return list;
  }

  void _replaceInMemory(MediaAsset asset) {
    final idx = _assets.indexWhere((a) => a.id == asset.id);
    if (idx >= 0) {
      _assets[idx] = asset;
    } else {
      _assets.insert(0, asset);
    }
  }
}
