import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/conversion_job.dart';
import '../models/library_models.dart';
import '../models/media_asset.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  Database? _db;

  Future<Database?> get database async {
    if (_db != null && _db!.isOpen) return _db;
    try {
      if (!Platform.isAndroid && !Platform.isIOS) {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      }
      _db = await _initDatabase();
      return _db;
    } catch (e) {
      return null;
    }
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'v2a_converter.db');

    return await openDatabase(
      path,
      version: 5,
      onCreate: (db, version) async {
        await _createSchemaV3(db);
        await _createMediaTablesV4(db);
        await _createDismissedTableV5(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _addMissingColumns(db, 'jobs', {
            'audioStreamIndex': 'INTEGER DEFAULT 0',
            'selectedAudioTrackIndexes': 'TEXT',
            'silenceThresholdDb': 'REAL DEFAULT -50.0',
            'silenceMinDurationSec': 'REAL DEFAULT 0.5',
            'silenceTrimMode': 'TEXT DEFAULT "leadingAndTrailing"',
            'destinationMode': 'TEXT DEFAULT "configuredDirectory"',
            'metaAlbumArtist': 'TEXT',
            'metaTrackNumber': 'TEXT',
            'metaDiscNumber': 'TEXT',
            'metaComposer': 'TEXT',
            'metaCopyright': 'TEXT',
            'metaComment': 'TEXT',
            'metaLyrics': 'TEXT',
            'metaLanguage': 'TEXT',
            'metaStrip': 'INTEGER DEFAULT 0',
            'metaPreserve': 'INTEGER DEFAULT 1',
          });
        }
        if (oldVersion < 3) {
          await _addMissingColumns(db, 'jobs', {
            'sourceChannels': 'INTEGER DEFAULT 2',
            'sourceSampleRateHz': 'INTEGER DEFAULT 44100',
            'metaCustomTags': 'TEXT',
            'processingConfig': 'TEXT',
            'processingMethod': 'TEXT',
            'diagnosticLog': 'TEXT',
          });
          await _createLibraryTables(db);
        }
        if (oldVersion < 4) {
          await _createMediaTablesV4(db);
        }
        if (oldVersion < 5) {
          await _createDismissedTableV5(db);
        }
      },
    );
  }

  Future<void> _createSchemaV3(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS jobs (
        id TEXT PRIMARY KEY,
        sourcePath TEXT,
        sourceFileName TEXT,
        sourceSizeBytes INTEGER,
        sourceDurationMs INTEGER,
        selectedAudioTrackIndex INTEGER,
        audioStreamIndex INTEGER DEFAULT 0,
        selectedAudioTrackIndexes TEXT,
        selectedAudioCodec TEXT,
        sourceChannels INTEGER DEFAULT 2,
        sourceSampleRateHz INTEGER DEFAULT 44100,
        format TEXT,
        mode TEXT,
        preset TEXT,
        bitrateKbps INTEGER,
        sampleRateHz INTEGER,
        channelMode TEXT,
        vbrEnabled INTEGER,
        vbrQuality INTEGER,
        volumeGainDb REAL,
        normalizeLoudness INTEGER,
        trimStartMs INTEGER,
        trimEndMs INTEGER,
        fadeInSec REAL,
        fadeOutSec REAL,
        trimSilence INTEGER,
        silenceThresholdDb REAL,
        silenceMinDurationSec REAL,
        silenceTrimMode TEXT,
        destinationMode TEXT,
        metaTitle TEXT,
        metaArtist TEXT,
        metaAlbum TEXT,
        metaAlbumArtist TEXT,
        metaYear TEXT,
        metaGenre TEXT,
        metaTrackNumber TEXT,
        metaDiscNumber TEXT,
        metaComposer TEXT,
        metaCopyright TEXT,
        metaComment TEXT,
        metaLyrics TEXT,
        metaLanguage TEXT,
        metaArtwork TEXT,
        metaStrip INTEGER,
        metaPreserve INTEGER,
        metaCustomTags TEXT,
        processingConfig TEXT,
        processingMethod TEXT,
        diagnosticLog TEXT,
        requestedFileName TEXT,
        outputDirectory TEXT,
        finalOutputPath TEXT,
        status TEXT,
        progress REAL,
        speedRatio REAL,
        currentTimeMs INTEGER,
        elapsedSeconds INTEGER,
        estimatedRemainingSeconds INTEGER,
        outputSizeBytes INTEGER,
        errorMessage TEXT,
        createdAt TEXT,
        completedAt TEXT
      )
    ''');

    await _createLibraryTables(db);
  }

  Future<void> _createLibraryTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE,
        createdAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playlistName TEXT,
        filePath TEXT,
        title TEXT,
        artist TEXT,
        durationMs INTEGER,
        addedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS playback_history (
        filePath TEXT PRIMARY KEY,
        title TEXT,
        durationMs INTEGER,
        playedAt TEXT
      )
    ''');
  }

  Future<void> _createMediaTablesV4(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS media_assets (
        id TEXT PRIMARY KEY,
        contentUri TEXT NOT NULL,
        filePath TEXT,
        mediaStoreId INTEGER,
        originalFileName TEXT,
        displayName TEXT,
        mimeType TEXT,
        extension TEXT,
        category TEXT,
        durationMs INTEGER DEFAULT 0,
        sizeBytes INTEGER DEFAULT 0,
        videoWidth INTEGER,
        videoHeight INTEGER,
        videoCodec TEXT,
        frameRate REAL,
        videoBitrateKbps INTEGER,
        containerFormat TEXT,
        audioCodec TEXT,
        audioBitrateKbps INTEGER,
        sampleRateHz INTEGER,
        channelCount INTEGER,
        channelLayout TEXT,
        audioTracksJson TEXT,
        subtitleTracksJson TEXT,
        embeddedTagsJson TEXT,
        thumbnailPath TEXT,
        artworkPath TEXT,
        importDate TEXT,
        modifiedAt TEXT,
        sourceLocation TEXT,
        folderName TEXT,
        relativePath TEXT,
        availabilityStatus TEXT DEFAULT 'available',
        isAnalyzed INTEGER DEFAULT 0,
        analyzedSizeBytes INTEGER DEFAULT 0,
        analyzedModifiedMs INTEGER DEFAULT 0,
        lastPlaybackPositionMs INTEGER DEFAULT 0,
        lastPlayedAt TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_media_category ON media_assets(category)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_media_modified ON media_assets(modifiedAt DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_media_uri ON media_assets(contentUri)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS shared_selection (
        key TEXT PRIMARY KEY,
        activeAssetId TEXT,
        selectedAssetIdsJson TEXT,
        updatedAt TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS external_subtitles (
        id TEXT PRIMARY KEY,
        assetId TEXT NOT NULL,
        uri TEXT NOT NULL,
        fileName TEXT NOT NULL,
        mimeType TEXT,
        language TEXT,
        offsetMs INTEGER DEFAULT 0,
        addedAt TEXT
      )
    ''');
  }

  Future<void> _createDismissedTableV5(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dismissed_assets (
        id TEXT PRIMARY KEY,
        contentUri TEXT,
        filePath TEXT,
        dismissedAt TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dismissed_uri ON dismissed_assets(contentUri)',
    );
  }

  Future<void> _addMissingColumns(
    Database db,
    String table,
    Map<String, String> columns,
  ) async {
    final existingColumns = <String>{};
    final info = await db.rawQuery('PRAGMA table_info($table)');
    for (final row in info) {
      final colName = row['name'] as String?;
      if (colName != null) existingColumns.add(colName);
    }

    for (final entry in columns.entries) {
      if (!existingColumns.contains(entry.key)) {
        try {
          await db.execute(
            'ALTER TABLE $table ADD COLUMN ${entry.key} ${entry.value}',
          );
        } catch (_) {}
      }
    }
  }

  // ==================== Conversion Jobs ====================

  Future<void> insertJob(ConversionJob job) async {
    final db = await database;
    if (db == null) return;
    await db.insert('jobs', job.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> updateJob(ConversionJob job) async {
    final db = await database;
    if (db == null) return;
    await db.update('jobs', job.toMap(), where: 'id = ?', whereArgs: [job.id]);
  }

  Future<void> deleteJob(String id) async {
    final db = await database;
    if (db == null) return;
    await db.delete('jobs', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ConversionJob>> getAllJobs() async {
    final db = await database;
    if (db == null) return [];
    final results = await db.query('jobs', orderBy: 'createdAt DESC');
    return results.map((m) => ConversionJob.fromMap(m)).toList();
  }

  Future<List<ConversionJob>> getHistory() async {
    final db = await database;
    if (db == null) return [];
    final results = await db.query(
      'jobs',
      where: 'status = ?',
      whereArgs: [JobStatus.completed.name],
      orderBy: 'completedAt DESC',
    );
    return results.map((m) => ConversionJob.fromMap(m)).toList();
  }

  Future<void> clearCompletedHistory() async {
    final db = await database;
    if (db == null) return;
    await db.delete('jobs', where: 'status = ?', whereArgs: [JobStatus.completed.name]);
  }

  /// Marks any in-flight conversion states as interrupted upon restart.
  /// Never pretends an interrupted FFmpeg process is still running.
  Future<void> recoverInterruptedJobs() async {
    final db = await database;
    if (db == null) return;
    await db.update(
      'jobs',
      {
        'status': JobStatus.interrupted.name,
        'errorMessage':
            'Conversion was interrupted by app restart. Tap Retry to re-validate and run safely.',
      },
      where: 'status IN (?, ?, ?, ?, ?, ?)',
      whereArgs: [
        JobStatus.validating.name,
        JobStatus.inspecting.name,
        JobStatus.preparing.name,
        JobStatus.running.name,
        JobStatus.finalizing.name,
        JobStatus.cancelling.name,
      ],
    );
  }

  // ==================== Playlists & Playback History ====================

  Future<void> createPlaylist(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final db = await database;
    if (db == null) return;
    await db.insert(
      'playlists',
      {'name': clean, 'createdAt': DateTime.now().toIso8601String()},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> renamePlaylist(String oldName, String newName) async {
    final cleanNew = newName.trim();
    if (cleanNew.isEmpty || oldName == cleanNew) return;
    final db = await database;
    if (db == null) return;
    await db.transaction((txn) async {
      await txn.update(
        'playlists',
        {'name': cleanNew},
        where: 'name = ?',
        whereArgs: [oldName],
      );
      await txn.update(
        'playlist_items',
        {'playlistName': cleanNew},
        where: 'playlistName = ?',
        whereArgs: [oldName],
      );
    });
  }

  Future<void> deletePlaylist(String name) async {
    final db = await database;
    if (db == null) return;
    await db.transaction((txn) async {
      await txn.delete('playlist_items', where: 'playlistName = ?', whereArgs: [name]);
      await txn.delete('playlists', where: 'name = ?', whereArgs: [name]);
    });
  }

  Future<List<AudioPlaylist>> getPlaylists() async {
    final db = await database;
    if (db == null) return [];
    final rows = await db.query('playlists', orderBy: 'createdAt DESC');
    final items = await db.query('playlist_items', orderBy: 'addedAt ASC');

    final Map<String, List<PlaylistTrack>> grouped = {};
    for (final row in items) {
      final pName = row['playlistName'] as String? ?? '';
      grouped.putIfAbsent(pName, () => []).add(
            PlaylistTrack(
              id: row['id'] as int? ?? 0,
              playlistName: pName,
              filePath: row['filePath'] as String? ?? '',
              title: row['title'] as String? ?? '',
              artist: row['artist'] as String? ?? '',
              durationMs: row['durationMs'] as int? ?? 0,
              addedAt: DateTime.tryParse(row['addedAt'] as String? ?? '') ??
                  DateTime.now(),
            ),
          );
    }

    return rows.map((r) {
      final name = r['name'] as String? ?? '';
      return AudioPlaylist(
        id: r['id'] as int? ?? 0,
        name: name,
        createdAt:
            DateTime.tryParse(r['createdAt'] as String? ?? '') ?? DateTime.now(),
        tracks: grouped[name] ?? const [],
      );
    }).toList();
  }

  Future<void> addTrackToPlaylist({
    required String playlistName,
    required String filePath,
    required String title,
    String artist = '',
    int durationMs = 0,
  }) async {
    final db = await database;
    if (db == null) return;
    await createPlaylist(playlistName);
    final existing = await db.query(
      'playlist_items',
      where: 'playlistName = ? AND filePath = ?',
      whereArgs: [playlistName, filePath],
    );
    if (existing.isNotEmpty) return;

    await db.insert('playlist_items', {
      'playlistName': playlistName,
      'filePath': filePath,
      'title': title,
      'artist': artist,
      'durationMs': durationMs,
      'addedAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> removeTrackFromPlaylist(int itemId) async {
    final db = await database;
    if (db == null) return;
    await db.delete('playlist_items', where: 'id = ?', whereArgs: [itemId]);
  }

  Future<void> recordPlayback({
    required String filePath,
    required String title,
    int durationMs = 0,
  }) async {
    final db = await database;
    if (db == null) return;
    await db.insert(
      'playback_history',
      {
        'filePath': filePath,
        'title': title,
        'durationMs': durationMs,
        'playedAt': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, DateTime>> getRecentlyPlayedMap() async {
    final db = await database;
    if (db == null) return {};
    final rows = await db.query('playback_history', orderBy: 'playedAt DESC');
    final map = <String, DateTime>{};
    for (final row in rows) {
      final path = row['filePath'] as String?;
      final dt = DateTime.tryParse(row['playedAt'] as String? ?? '');
      if (path != null && dt != null) {
        map[path] = dt;
      }
    }
    return map;
  }

  Future<void> removePlaybackRecord(String filePath) async {
    final db = await database;
    if (db == null) return;
    await db.delete('playback_history', where: 'filePath = ?', whereArgs: [filePath]);
    await db.delete('playlist_items', where: 'filePath = ?', whereArgs: [filePath]);
  }

  // ==================== Centralized MediaAssets & Shared State ====================

  Future<void> upsertMediaAsset(MediaAsset asset) async {
    final db = await database;
    if (db == null) return;
    await db.insert(
      'media_assets',
      asset.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertMediaAssetsBatch(List<MediaAsset> assets) async {
    if (assets.isEmpty) return;
    final db = await database;
    if (db == null) return;
    final batch = db.batch();
    for (final asset in assets) {
      batch.insert(
        'media_assets',
        asset.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<MediaAsset>> queryMediaAssets({
    MediaCategory? category,
    String? folderName,
    String? searchQuery,
    String orderBy = 'modifiedAt DESC',
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    if (db == null) return const [];

    final whereParts = <String>[];
    final args = <Object?>[];

    if (category != null) {
      whereParts.add('category = ?');
      args.add(category.name);
    }
    if (folderName != null && folderName.isNotEmpty && folderName != 'ALL') {
      whereParts.add('folderName = ?');
      args.add(folderName);
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final like = '%${searchQuery.trim().toLowerCase()}%';
      whereParts.add(
        '(LOWER(displayName) LIKE ? OR LOWER(originalFileName) LIKE ? OR LOWER(folderName) LIKE ? OR LOWER(embeddedTagsJson) LIKE ?)',
      );
      args.addAll([like, like, like, like]);
    }

    final rows = await db.query(
      'media_assets',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
    return rows.map((r) => MediaAsset.fromMap(r)).toList();
  }

  Future<MediaAsset?> getMediaAssetById(String id) async {
    final db = await database;
    if (db == null) return null;
    final rows = await db.query(
      'media_assets',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MediaAsset.fromMap(rows.first);
  }

  Future<MediaAsset?> findMediaAssetByUriOrPath(String uriOrPath) async {
    final db = await database;
    if (db == null) return null;
    final rows = await db.query(
      'media_assets',
      where: 'contentUri = ? OR filePath = ?',
      whereArgs: [uriOrPath, uriOrPath],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MediaAsset.fromMap(rows.first);
  }

  Future<void> deleteMediaAsset(String id) async {
    final db = await database;
    if (db == null) return;
    await db.transaction((txn) async {
      await txn.delete('external_subtitles', where: 'assetId = ?', whereArgs: [id]);
      await txn.delete('media_assets', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> dismissAsset({
    required String id,
    required String contentUri,
    String? filePath,
  }) async {
    final db = await database;
    if (db == null) return;
    await db.insert(
      'dismissed_assets',
      {
        'id': id,
        'contentUri': contentUri,
        'filePath': filePath,
        'dismissedAt': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> undismissAsset(String id, {String? contentUri, String? filePath}) async {
    final db = await database;
    if (db == null) return;
    await db.delete(
      'dismissed_assets',
      where: 'id = ? OR contentUri = ? OR (filePath IS NOT NULL AND filePath = ?)',
      whereArgs: [id, contentUri ?? id, filePath ?? ''],
    );
  }

  Future<Set<String>> getDismissedKeys() async {
    final db = await database;
    if (db == null) return const {};
    final rows = await db.query('dismissed_assets');
    final keys = <String>{};
    for (final r in rows) {
      final id = r['id'] as String?;
      final uri = r['contentUri'] as String?;
      final fp = r['filePath'] as String?;
      if (id != null && id.isNotEmpty) keys.add(id);
      if (uri != null && uri.isNotEmpty) keys.add(uri);
      if (fp != null && fp.isNotEmpty) keys.add(p.normalize(fp));
    }
    return keys;
  }

  Future<void> deleteJobsByOutputPath(String outputPath) async {
    final db = await database;
    if (db == null || outputPath.isEmpty) return;
    await db.delete('jobs', where: 'finalOutputPath = ?', whereArgs: [outputPath]);
  }

  Future<void> updateMediaPlaybackPosition(String id, int positionMs) async {
    final db = await database;
    if (db == null) return;
    await db.update(
      'media_assets',
      {
        'lastPlaybackPositionMs': positionMs,
        'lastPlayedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateMediaAvailability(
    String id,
    MediaAvailability availability,
  ) async {
    final db = await database;
    if (db == null) return;
    await db.update(
      'media_assets',
      {'availabilityStatus': availability.name},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> saveSharedSelection({
    required String? activeAssetId,
    required List<String> selectedAssetIds,
  }) async {
    final db = await database;
    if (db == null) return;
    await db.insert(
      'shared_selection',
      {
        'key': 'global',
        'activeAssetId': activeAssetId,
        'selectedAssetIdsJson': jsonEncode(selectedAssetIds),
        'updatedAt': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<({String? activeAssetId, List<String> selectedIds})> loadSharedSelection() async {
    final db = await database;
    if (db == null) return (activeAssetId: null, selectedIds: const <String>[]);
    final rows = await db.query(
      'shared_selection',
      where: 'key = ?',
      whereArgs: ['global'],
      limit: 1,
    );
    if (rows.isEmpty) return (activeAssetId: null, selectedIds: const <String>[]);
    final row = rows.first;
    final active = row['activeAssetId'] as String?;
    final raw = row['selectedAssetIdsJson'] as String?;
    final ids = <String>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          ids.addAll(decoded.map((e) => e.toString()));
        }
      } catch (_) {}
    }
    return (activeAssetId: active, selectedIds: ids);
  }

  Future<void> upsertExternalSubtitle(ExternalSubtitleAttachment sub) async {
    final db = await database;
    if (db == null) return;
    await db.insert(
      'external_subtitles',
      sub.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<ExternalSubtitleAttachment>> getExternalSubtitlesForAsset(
    String assetId,
  ) async {
    final db = await database;
    if (db == null) return const [];
    final rows = await db.query(
      'external_subtitles',
      where: 'assetId = ?',
      whereArgs: [assetId],
      orderBy: 'addedAt DESC',
    );
    return rows.map((r) => ExternalSubtitleAttachment.fromMap(r)).toList();
  }

  Future<void> deleteExternalSubtitle(String subId) async {
    final db = await database;
    if (db == null) return;
    await db.delete('external_subtitles', where: 'id = ?', whereArgs: [subId]);
  }
}
