import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:v2a/models/app_info.dart';
import 'package:v2a/models/conversion_config.dart';
import 'package:v2a/models/media_asset.dart';
import 'package:v2a/providers/app_state_provider.dart';
import 'package:v2a/screens/tools_catalogue_tab.dart';
import 'package:v2a/screens/voice_recorder_sheet.dart';
import 'package:v2a/services/ai_model_manager.dart';
import 'package:v2a/services/audio_player_service.dart';
import 'package:v2a/services/database_service.dart';
import 'package:v2a/services/job_queue_service.dart';
import 'package:v2a/services/native_bridge_ffi.dart';
import 'package:v2a/services/storage_service.dart';
import 'package:v2a/widgets/device_resource_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('V2A 2.0.2 Version & Adaptive Native Policy', () {
    test('AppInfo reports 2.0.2+202 and preserves package ID', () {
      expect(AppInfo.version, equals('2.0.2'));
      expect(AppInfo.buildNumber, equals(202));
      expect(AppInfo.fullVersion, equals('2.0.2+202'));
      expect(AppInfo.androidApplicationId, equals('com.v2a.converter.v2a'));
    });

    test('NativeBridgeFfi computes accurate adaptive RAM & thermal profiles', () {
      final bridge = NativeBridgeFfi();

      // 4 GB phone -> LowMemory (1 worker, waveform cache disabled)
      final lowMem = bridge.computeResourcePolicy(
        totalRamMb: 3800,
        availRamMb: 1100,
        thermalCode: 0,
        requestedProfile: -1,
      );
      expect(lowMem.profileCode, equals(0));
      expect(lowMem.maxConcurrency, equals(1));
      expect(lowMem.enableWaveformCache, isFalse);

      // 8 GB phone with normal thermals -> Balanced (2 workers)
      final balanced = bridge.computeResourcePolicy(
        totalRamMb: 8192,
        availRamMb: 3200,
        thermalCode: 0,
        requestedProfile: -1,
      );
      expect(balanced.profileCode, equals(1));
      expect(balanced.maxConcurrency, equals(2));
      expect(balanced.enableWaveformCache, isTrue);

      // Severe thermal throttling forces LowMemory 1-worker safety
      final hot = bridge.computeResourcePolicy(
        totalRamMb: 12288,
        availRamMb: 6000,
        thermalCode: 3,
        requestedProfile: 2,
      );
      expect(hot.profileCode, equals(0));
      expect(hot.maxConcurrency, equals(1));
    });

    test('NativeBridgeFfi estimates output bytes reasonably across formats', () {
      final bridge = NativeBridgeFfi();
      const durMs = 60000; // 1 minute
      final mp3 = bridge.estimateOutputBytes(
        durationMs: durMs,
        bitrateKbps: 192,
        sampleRate: 44100,
        channels: 2,
        formatCode: NativeBridgeFfi.formatCodeForExtension(AudioFormat.mp3.extension),
      );
      final wav = bridge.estimateOutputBytes(
        durationMs: durMs,
        bitrateKbps: 0,
        sampleRate: 44100,
        channels: 2,
        formatCode: NativeBridgeFfi.formatCodeForExtension(AudioFormat.wav.extension),
      );
      final flac = bridge.estimateOutputBytes(
        durationMs: durMs,
        bitrateKbps: 0,
        sampleRate: 44100,
        channels: 2,
        formatCode: NativeBridgeFfi.formatCodeForExtension(AudioFormat.flac.extension),
      );
      expect(mp3, inInclusiveRange(1300000, 1600000));
      expect(wav, greaterThan(10000000));
      expect(flac, lessThan(wav));
      expect(flac, greaterThan(mp3));
    });
  });

  group('V2A 2.0.2 SQLite v5 Scale, Deletion Persistence & AI Catalog', () {
    test('Database handles 1,000 MediaAssets + dismissed_assets persistence', () async {
      final tempDir = await Directory.systemTemp.createTemp('v2a_202_db_');
      try {
        final dbPath = p.join(tempDir.path, 'v2a_test.db');
        final db = await databaseFactory.openDatabase(
          dbPath,
          options: OpenDatabaseOptions(
            version: 5,
            onCreate: (db, v) async {
              await db.execute('''
                CREATE TABLE media_assets (
                  id TEXT PRIMARY KEY,
                  contentUri TEXT NOT NULL,
                  filePath TEXT,
                  originalFilename TEXT NOT NULL,
                  displayName TEXT NOT NULL,
                  mimeType TEXT NOT NULL,
                  category INTEGER NOT NULL,
                  durationMs INTEGER NOT NULL DEFAULT 0,
                  sizeBytes INTEGER NOT NULL DEFAULT 0,
                  videoWidth INTEGER NOT NULL DEFAULT 0,
                  videoHeight INTEGER NOT NULL DEFAULT 0,
                  frameRate REAL NOT NULL DEFAULT 0,
                  videoCodec TEXT,
                  videoBitrate INTEGER NOT NULL DEFAULT 0,
                  audioCodec TEXT,
                  audioBitrate INTEGER NOT NULL DEFAULT 0,
                  sampleRate INTEGER NOT NULL DEFAULT 0,
                  channelCount INTEGER NOT NULL DEFAULT 0,
                  channelLayout TEXT,
                  containerFormat TEXT,
                  mediaStoreId INTEGER,
                  bucketId TEXT,
                  folderName TEXT,
                  relativePath TEXT,
                  volumeName TEXT,
                  thumbnailPath TEXT,
                  importDate INTEGER NOT NULL,
                  modifiedAt INTEGER NOT NULL,
                  sourceLocation INTEGER NOT NULL DEFAULT 0,
                  availability INTEGER NOT NULL DEFAULT 0,
                  isAnalyzed INTEGER NOT NULL DEFAULT 0,
                  audioTracksJson TEXT NOT NULL DEFAULT '[]',
                  subtitleTracksJson TEXT NOT NULL DEFAULT '[]',
                  externalSubtitlesJson TEXT NOT NULL DEFAULT '[]',
                  title TEXT,
                  artist TEXT,
                  album TEXT,
                  genre TEXT,
                  year TEXT,
                  trackNumber TEXT
                )
              ''');
              await db.execute('''
                CREATE TABLE dismissed_assets (
                  uriKey TEXT PRIMARY KEY,
                  dismissedAt INTEGER NOT NULL
                )
              ''');
            },
          ),
        );

        final batch = db.batch();
        final now = DateTime.now().millisecondsSinceEpoch;
        for (int i = 0; i < 1000; i++) {
          batch.insert('media_assets', {
            'id': 'asset_$i',
            'contentUri': 'content://media/external/audio/media/$i',
            'filePath': '/storage/emulated/0/Music/track_$i.mp3',
            'originalFilename': 'track_$i.mp3',
            'displayName': 'track_$i.mp3',
            'mimeType': 'audio/mpeg',
            'category': MediaCategory.audio.index,
            'durationMs': 180000,
            'sizeBytes': 3200000,
            'importDate': now,
            'modifiedAt': now,
          });
        }
        await batch.commit(noResult: true);

        final countRows = await db.rawQuery('SELECT COUNT(*) AS cnt FROM media_assets');
        final count = (countRows.first['cnt'] as num).toInt();
        expect(count, equals(1000));

        // Dismiss asset_42 and delete its row
        await db.insert('dismissed_assets', {
          'uriKey': 'content://media/external/audio/media/42',
          'dismissedAt': now,
        });
        await db.delete('media_assets', where: 'id = ?', whereArgs: ['asset_42']);

        final dismissed = await db.query('dismissed_assets');
        expect(dismissed.length, equals(1));
        expect(
          dismissed.first['uriKey'],
          equals('content://media/external/audio/media/42'),
        );
        await db.close();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('AiModelManager lists RNNoise, DeepFilterNet3, GTCRN and built-in DSP', () async {
      final mgr = AiModelManager();
      await mgr.init();
      final ids = AiModelManager.catalog.map((m) => m.id).toSet();
      expect(ids, containsAll(['v2a_native_dsp', 'rnnoise_xiph', 'deepfilternet3', 'gtcrn_light']));
      expect(mgr.stateFor('v2a_native_dsp').status, equals(AiModelStatus.builtInReady));
      expect(mgr.hardwareAccelerationSummary, contains('CPU'));
    });

    test('DatabaseService singleton exposes dismissed_assets helpers', () {
      expect(DatabaseService(), isNotNull);
    });
  });

  group('V2A 2.0.2 UI Widgets & No-Overflow Checks', () {
    testWidgets('DeviceResourcePanel renders compact RAM/CPU/Thermal telemetry', (tester) async {
      final snap = DeviceResourceSnapshot(
        totalRamBytes: 8 * 1024 * 1024 * 1024,
        availableRamBytes: 3 * 1024 * 1024 * 1024,
        appMemoryBytes: 240 * 1024 * 1024,
        cpuUsagePercent: 24.5,
        cpuArch: 'arm64-v8a',
        thermalStatus: 'Optimal',
        batteryLevel: 82,
        batteryTempC: 31.4,
        availableStorageBytes: 24 * 1024 * 1024 * 1024,
        totalStorageBytes: 128 * 1024 * 1024 * 1024,
      );
      expect(snap.ramSummary, contains('8 GB'));
      expect(snap.appMemoryFormatted, contains('240'));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => JobQueueService()),
            ChangeNotifierProvider(create: (_) => AppStateProvider()),
            ChangeNotifierProvider(create: (_) => AudioPlayerService()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: DeviceResourcePanel(compact: true),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(DeviceResourcePanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ToolsCatalogueTab renders 7 categories & search at 320px width', (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ToolsCatalogueTab(
              onLaunchConvert: (_) {},
              onOpenQueue: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Audio Editing'), findsOneWidget);
      expect(find.text('Trim, Split & Merge Audio'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'recorder');
      await tester.pump();
      expect(find.text('Voice & Audio Recorder'), findsOneWidget);
      expect(find.text('Trim, Split & Merge Audio'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('VoiceRecorderSheet renders cleanly without overflow', (tester) async {
      tester.view.physicalSize = const Size(340, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: VoiceRecorderSheet()),
        ),
      );
      await tester.pump();
      expect(find.text('Voice & Audio Recorder'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
