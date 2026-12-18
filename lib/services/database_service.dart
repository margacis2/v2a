import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/conversion_job.dart';
import '../models/library_models.dart';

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
      version: 3,
      onCreate: (db, version) async {
        await _createSchemaV3(db);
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
}
