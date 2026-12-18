import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:v2a/models/app_info.dart';
import 'package:v2a/models/conversion_job.dart';
import 'package:v2a/models/media_asset.dart';
import 'package:v2a/models/media_file.dart';
import 'package:v2a/screens/media_browser_screen.dart';
import 'package:v2a/screens/media_details_screen.dart';
import 'package:v2a/services/database_service.dart';
import 'package:v2a/services/media_repository.dart';
import 'package:v2a/services/media_storage_bridge.dart';
import 'package:v2a/services/subtitle_sync_helper.dart';
import 'package:v2a/widgets/permission_gate_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDbDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDbDir = await Directory.systemTemp.createTemp('v2a_arch_test_');
    await databaseFactoryFfi.setDatabasesPath(tempDbDir.path);
  });

  tearDownAll(() async {
    final db = await DatabaseService().database;
    await db?.close();
    if (await tempDbDir.exists()) {
      await tempDbDir.delete(recursive: true);
    }
  });

  group('V2A 2.0.1 Identity & MediaAsset Architecture', () {
    test('AppInfo reports 2.0.1+201 and official repository', () {
      expect(AppInfo.version, equals('2.0.1'));
      expect(AppInfo.buildNumber, equals(201));
      expect(AppInfo.fullVersion, equals('2.0.1+201'));
      expect(AppInfo.androidApplicationId, equals('com.v2a.converter.v2a'));
      expect(AppInfo.githubRepoUrl, equals('https://github.com/margacis2/v2a'));
    });

    test('Canonical ID deduplicates identical URIs, paths, and MediaStore IDs', () {
      final id1 = MediaAsset.computeCanonicalId(
        contentUri: 'content://media/external/video/media/42',
      );
      final id2 = MediaAsset.computeCanonicalId(
        contentUri: 'content://media/external/video/media/42',
        filePath: '/sdcard/Movies/clip.mp4',
      );
      expect(id1, equals(id2));

      final ms1 = MediaAsset.computeCanonicalId(mediaStoreId: 99);
      final ms2 = MediaAsset.computeCanonicalId(mediaStoreId: 99);
      expect(ms1, equals(ms2));
      expect(ms1, isNot(equals(id1)));
    });

    test('needsReanalysis invalidates cache only when size or mtime changes', () {
      final now = DateTime(2026, 5, 1, 12, 0, 0);
      final asset = MediaAsset(
        id: 'asset_a',
        contentUri: 'file:///tmp/movie.mp4',
        filePath: '/tmp/movie.mp4',
        originalFileName: 'movie.mp4',
        displayName: 'movie.mp4',
        mimeType: 'video/mp4',
        extension: '.mp4',
        category: MediaCategory.video,
        durationMs: 65000,
        sizeBytes: 12000000,
        modifiedAt: now,
        importDate: now,
        isAnalyzed: true,
        analyzedSizeBytes: 12000000,
        analyzedModifiedMs: now.millisecondsSinceEpoch,
      );

      expect(asset.needsReanalysis, isFalse);

      final resized = asset.copyWith(sizeBytes: 12000500);
      expect(resized.needsReanalysis, isTrue);

      final modified = asset.copyWith(
        modifiedAt: now.add(const Duration(seconds: 10)),
      );
      expect(modified.needsReanalysis, isTrue);
    });

    test('MediaAsset <-> MediaFile roundtrip preserves streams and video telemetry', () {
      final now = DateTime.now();
      final asset = MediaAsset(
        id: 'asset_rt',
        contentUri: 'content://media/external/video/media/501',
        originalFileName: 'concert.mkv',
        displayName: 'concert.mkv',
        mimeType: 'video/x-matroska',
        extension: '.mkv',
        category: MediaCategory.video,
        durationMs: 185000,
        sizeBytes: 42000000,
        videoWidth: 1920,
        videoHeight: 1080,
        videoCodec: 'h264',
        frameRate: 59.94,
        videoBitrateKbps: 6400,
        containerFormat: 'matroska',
        audioCodec: 'aac',
        audioBitrateKbps: 256,
        sampleRateHz: 48000,
        channelCount: 2,
        channelLayout: 'stereo',
        audioTracks: [
          AudioTrackInfo(
            index: 1,
            audioStreamIndex: 0,
            codec: 'aac',
            language: 'eng',
            channels: 2,
            sampleRate: 48000,
            bitrateKbps: 256,
            isDefault: true,
          ),
        ],
        subtitleTracks: const [
          SubtitleTrackInfo(
            index: 2,
            subtitleStreamIndex: 0,
            codec: 'subrip',
            language: 'eng',
            title: 'English CC',
            isDefault: true,
          ),
        ],
        embeddedTags: const AudioMetadataTags(title: 'Live Concert'),
        importDate: now,
        modifiedAt: now,
      );

      final mf = asset.toMediaFile();
      expect(mf.frameRate, closeTo(59.94, 0.01));
      expect(mf.videoBitrateKbps, equals(6400));
      expect(mf.containerFormat, equals('matroska'));
      expect(mf.subtitleTracks, hasLength(1));
      expect(mf.subtitleTracks.first.title, equals('English CC'));
    });
  });

  group('SubtitleSyncHelper', () {
    test('shifts SRT timestamps positively and clamps negative shifts cleanly', () {
      const sampleSrt = '1\n'
          '00:00:01,000 --> 00:00:03,500\n'
          'Hello V2A\n';

      final forward = SubtitleSyncHelper.shiftSubtitleContent(
        sampleSrt,
        offsetMs: 1250,
      );
      expect(forward, contains('00:00:02,250 --> 00:00:04,750'));

      final clamped = SubtitleSyncHelper.shiftSubtitleContent(
        sampleSrt,
        offsetMs: -2500,
      );
      expect(clamped, contains('00:00:00,000 --> 00:00:01,000'));
    });

    test('shifts WebVTT short and long timestamps preserving dot millisecond separator', () {
      const sampleVtt = 'WEBVTT\n\n'
          '00:02.500 --> 00:05.000 align:center\n'
          'Caption text\n';

      final shifted = SubtitleSyncHelper.shiftSubtitleContent(
        sampleVtt,
        offsetMs: 500,
        isVtt: true,
      );
      expect(shifted, contains('00:00:03.000 --> 00:00:05.500 align:center'));
    });
  });

  group('SQLite v4 & Centralized MediaRepository Sharing', () {
    test('DatabaseService persists media assets, selection state, subtitles & playback pos', () async {
      final db = DatabaseService();
      final now = DateTime.now();

      final video = MediaAsset(
        id: 'vid_persist_1',
        contentUri: 'content://media/external/video/media/777',
        originalFileName: 'lecture.mp4',
        displayName: 'lecture.mp4',
        mimeType: 'video/mp4',
        extension: '.mp4',
        category: MediaCategory.video,
        durationMs: 90000,
        sizeBytes: 8500000,
        videoWidth: 1280,
        videoHeight: 720,
        videoCodec: 'h264',
        audioCodec: 'aac',
        importDate: now,
        modifiedAt: now,
        isAnalyzed: true,
      );

      await db.upsertMediaAsset(video);
      final found = await db.findMediaAssetByUriOrPath(
        'content://media/external/video/media/777',
      );
      expect(found, isNotNull);
      expect(found!.displayName, equals('lecture.mp4'));
      expect(found.category, equals(MediaCategory.video));

      await db.updateMediaPlaybackPosition(video.id, 34500);
      final updated = await db.getMediaAssetById(video.id);
      expect(updated?.lastPlaybackPositionMs, equals(34500));

      await db.saveSharedSelection(
        activeAssetId: video.id,
        selectedAssetIds: [video.id],
      );
      final sel = await db.loadSharedSelection();
      expect(sel.activeAssetId, equals(video.id));
      expect(sel.selectedIds, contains(video.id));

      final sub = ExternalSubtitleAttachment(
        id: 'sub_1',
        assetId: video.id,
        uri: 'content://com.android.providers.downloads.documents/document/12',
        fileName: 'lecture.en.srt',
        offsetMs: 250,
        addedAt: now,
      );
      await db.upsertExternalSubtitle(sub);
      final subs = await db.getExternalSubtitlesForAsset(video.id);
      expect(subs, hasLength(1));
      expect(subs.first.fileName, equals('lecture.en.srt'));
      expect(subs.first.offsetMs, equals(250));

      await db.deleteExternalSubtitle('sub_1');
      await db.deleteMediaAsset(video.id);
    });

    test('MediaRepository separates Video & Audio and deduplicates repeated imports', () async {
      final repo = MediaRepository();
      await repo.init(autoScanIfPermitted: false);

      final sampleVideoPath = p.join(tempDbDir.path, 'sample_video.mp4');
      await File(sampleVideoPath).writeAsBytes(List<int>.filled(128, 0));

      final imported1 = await repo.importUriOrPath(
        contentUri: sampleVideoPath,
        filePath: sampleVideoPath,
        displayName: 'sample_video.mp4',
        mimeType: 'video/mp4',
        sourceLocation: MediaSourceLocation.filesystem,
        analyzeNow: false,
      );
      final imported2 = await repo.importUriOrPath(
        contentUri: sampleVideoPath,
        filePath: sampleVideoPath,
        displayName: 'sample_video.mp4',
        mimeType: 'video/mp4',
        sourceLocation: MediaSourceLocation.filesystem,
        analyzeNow: false,
      );

      expect(imported1, isNotNull);
      expect(imported2?.id, equals(imported1!.id));
      expect(repo.videos.where((v) => v.id == imported1.id), hasLength(1));
      expect(repo.audios.where((a) => a.id == imported1.id), isEmpty);

      await repo.setActiveAsset(imported1);
      expect(repo.activeAssetId, equals(imported1.id));

      final filteredVideos = repo.filterAndSort(
        category: MediaCategory.video,
        query: 'sample_video',
      );
      expect(filteredVideos.any((v) => v.id == imported1.id), isTrue);

      await repo.removeAsset(imported1.id, deletePhysicalFile: true);
    });
  });

  group('V2A 2.0.1 Widgets: PermissionGateCard, MediaDetailsScreen & MediaBrowserScreen', () {
    testWidgets('PermissionGateCard renders denied, partial, permanentlyDenied, and granted states', (tester) async {
      var grantTapped = false;
      var settingsTapped = false;
      var safTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PermissionGateCard(
              status: const MediaPermissionStatus(
                sdkInt: 33,
                videoGranted: false,
                audioGranted: false,
                partialVisualGranted: false,
                hasAnyVisualAccess: false,
                hasAnyMediaAccess: false,
                isFullAccess: false,
                isPartialAccess: false,
                shouldShowRationale: true,
                hasAskedBefore: true,
                permanentlyDenied: false,
                state: MediaPermissionState.denied,
              ),
              onGrantPressed: () => grantTapped = true,
              onOpenSettings: () => settingsTapped = true,
              onImportSaf: () => safTapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Grant Media Access'), findsOneWidget);
      await tester.tap(find.text('Grant Media Access'));
      await tester.pump();
      expect(grantTapped, isTrue);

      await tester.tap(find.text('Import via System Picker'));
      await tester.pump();
      expect(safTapped, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PermissionGateCard(
              status: const MediaPermissionStatus(
                sdkInt: 34,
                videoGranted: false,
                audioGranted: false,
                partialVisualGranted: true,
                hasAnyVisualAccess: true,
                hasAnyMediaAccess: true,
                isFullAccess: false,
                isPartialAccess: true,
                shouldShowRationale: false,
                hasAskedBefore: true,
                permanentlyDenied: false,
                state: MediaPermissionState.partial,
              ),
              onGrantPressed: () {},
              onOpenSettings: () {},
              onImportSaf: () {},
            ),
          ),
        ),
      );
      expect(find.text('Partial Media Access Active'), findsOneWidget);
      expect(find.text('Allow All / More Media'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PermissionGateCard(
              status: const MediaPermissionStatus(
                sdkInt: 33,
                videoGranted: false,
                audioGranted: false,
                partialVisualGranted: false,
                hasAnyVisualAccess: false,
                hasAnyMediaAccess: false,
                isFullAccess: false,
                isPartialAccess: false,
                shouldShowRationale: false,
                hasAskedBefore: true,
                permanentlyDenied: true,
                state: MediaPermissionState.permanentlyDenied,
              ),
              onGrantPressed: () {},
              onOpenSettings: () => settingsTapped = true,
              onImportSaf: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Android Settings'));
      await tester.pump();
      expect(settingsTapped, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PermissionGateCard(
              status: MediaPermissionStatus.granted(),
              onGrantPressed: () {},
              onOpenSettings: () {},
              onImportSaf: () {},
            ),
          ),
        ),
      );
      expect(find.text('Grant Media Access'), findsNothing);
      expect(find.text('Open Android Settings'), findsNothing);
    });

    testWidgets('MediaDetailsScreen shows resolution, audio & subtitle streams', (tester) async {
      final now = DateTime.now();
      final asset = MediaAsset(
        id: 'detail_1',
        contentUri: 'file:///tmp/movie.mp4',
        originalFileName: 'movie.mp4',
        displayName: 'movie.mp4',
        mimeType: 'video/mp4',
        extension: '.mp4',
        category: MediaCategory.video,
        durationMs: 120000,
        sizeBytes: 15000000,
        videoWidth: 1920,
        videoHeight: 1080,
        videoCodec: 'hevc',
        frameRate: 30.0,
        audioCodec: 'aac',
        sampleRateHz: 48000,
        channelCount: 2,
        audioTracks: [
          AudioTrackInfo(index: 1, audioStreamIndex: 0, codec: 'aac', language: 'eng', isDefault: true),
        ],
        subtitleTracks: const [
          SubtitleTrackInfo(index: 2, subtitleStreamIndex: 0, codec: 'subrip', language: 'spa', title: 'Spanish'),
        ],
        importDate: now,
        modifiedAt: now,
        isAnalyzed: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaDetailsScreen(asset: asset),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('movie.mp4'), findsWidgets);
      expect(find.textContaining('1920x1080'), findsWidgets);
      await tester.scrollUntilVisible(find.textContaining('HEVC'), 200);
      expect(find.textContaining('HEVC'), findsWidgets);
      await tester.scrollUntilVisible(find.textContaining('Spanish'), 200);
      expect(find.textContaining('Spanish'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MediaBrowserScreen renders views and handles hierarchical Back safely', (tester) async {
      final browserKey = GlobalKey<MediaBrowserScreenState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaBrowserScreen(key: browserKey),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      await tester.enterText(find.byType(TextField), 'concert');
      await tester.pump();
      expect(browserKey.currentState!.handleBack(), isTrue);
      await tester.pump();
      expect(browserKey.currentState!.handleBack(), isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
