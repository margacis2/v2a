import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:v2a/models/audio_processing_config.dart';
import 'package:v2a/models/conversion_config.dart';
import 'package:v2a/models/conversion_job.dart';
import 'package:v2a/models/library_models.dart';
import 'package:v2a/services/audio_library_service.dart';
import 'package:v2a/services/database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService();
  final library = AudioLibraryService();

  group('SQLite v3 schema, crash recovery, playlists & AudioLibraryService', () {
    test('recovers all active/inflight job states on startup', () async {
      final statesToRecover = [
        JobStatus.validating,
        JobStatus.inspecting,
        JobStatus.preparing,
        JobStatus.running,
        JobStatus.finalizing,
        JobStatus.cancelling,
      ];

      final ids = <String>[];
      try {
        for (final st in statesToRecover) {
          final id = 'recover_${st.name}_${DateTime.now().microsecondsSinceEpoch}';
          ids.add(id);
          await db.insertJob(
            ConversionJob(
              id: id,
              sourcePath: '/tmp/sample.mp4',
              sourceFileName: 'sample.mp4',
              sourceSizeBytes: 2048,
              sourceDurationMs: 5000,
              format: AudioFormat.m4a,
              mode: ConversionMode.reEncode,
              processing: const AudioProcessingConfig(bassGainDb: 3.0),
              processingMethod: 'Standard Encoding',
              diagnosticLog: 'init log',
              requestedFileName: 'out.m4a',
              outputDirectory: '/tmp',
              status: st,
            ),
          );
        }

        await db.recoverInterruptedJobs();
        final all = await db.getAllJobs();
        for (final id in ids) {
          final restored = all.firstWhere((j) => j.id == id);
          expect(restored.status, equals(JobStatus.interrupted));
          expect(restored.processing.bassGainDb, equals(3.0));
          expect(restored.processingMethod, equals('Standard Encoding'));
        }
      } finally {
        for (final id in ids) {
          await db.deleteJob(id);
        }
      }
    });

    test('supports playlist creation, track management, renaming, and playback tracking', () async {
      const pName = 'V2A Test Mix';
      const renamed = 'V2A Renamed Mix';
      const fakeAudioPath = '/tmp/v2a_playlist_song.mp3';

      try {
        await db.deletePlaylist(pName);
        await db.deletePlaylist(renamed);

        await db.addTrackToPlaylist(
          playlistName: pName,
          filePath: fakeAudioPath,
          title: 'Song A',
          artist: 'Artist A',
          durationMs: 120000,
        );
        var playlists = await db.getPlaylists();
        var mix = playlists.firstWhere((pl) => pl.name == pName);
        expect(mix.tracks.length, equals(1));

        await db.renamePlaylist(pName, renamed);
        playlists = await db.getPlaylists();
        mix = playlists.firstWhere((pl) => pl.name == renamed);
        expect(mix.tracks.length, equals(1));

        await db.recordPlayback(filePath: fakeAudioPath, title: 'Song A', durationMs: 120000);
        final playedMap = await db.getRecentlyPlayedMap();
        expect(playedMap.containsKey(fakeAudioPath), isTrue);

        await db.removePlaybackRecord(fakeAudioPath);
      } finally {
        await db.deletePlaylist(pName);
        await db.deletePlaylist(renamed);
      }
    });

    test('detects exact SHA-256 and filename-pattern duplicates and organizes by format', () async {
      final tempDir = await Directory.systemTemp.createTemp('v2a_lib_test_');
      try {
        final f1 = File(p.join(tempDir.path, 'Track.mp3'));
        final f2 = File(p.join(tempDir.path, 'TrackCopy.mp3'));
        final f3 = File(p.join(tempDir.path, 'Track (1).mp3'));
        final f4 = File(p.join(tempDir.path, 'Master.flac'));

        final payload = List<int>.generate(4096, (i) => i % 256);
        await f1.writeAsBytes(payload);
        await f2.writeAsBytes(payload); // Exact hash match with f1
        await f3.writeAsBytes(List<int>.generate(2048, (i) => (i * 3) % 256)); // Pattern match
        await f4.writeAsBytes(List<int>.generate(1024, (i) => (i * 7) % 256));

        final now = DateTime.now();
        final items = [
          AudioLibraryItem(
            filePath: f1.path,
            fileName: p.basename(f1.path),
            format: 'MP3',
            codec: 'mp3',
            sizeBytes: await f1.length(),
            durationMs: 5000,
            sampleRateHz: 44100,
            channels: 2,
            bitrateKbps: 192,
            modifiedAt: now,
          ),
          AudioLibraryItem(
            filePath: f2.path,
            fileName: p.basename(f2.path),
            format: 'MP3',
            codec: 'mp3',
            sizeBytes: await f2.length(),
            durationMs: 5000,
            sampleRateHz: 44100,
            channels: 2,
            bitrateKbps: 192,
            modifiedAt: now,
          ),
          AudioLibraryItem(
            filePath: f3.path,
            fileName: p.basename(f3.path),
            format: 'MP3',
            codec: 'mp3',
            sizeBytes: await f3.length(),
            durationMs: 5000,
            sampleRateHz: 44100,
            channels: 2,
            bitrateKbps: 192,
            modifiedAt: now,
          ),
          AudioLibraryItem(
            filePath: f4.path,
            fileName: p.basename(f4.path),
            format: 'FLAC',
            codec: 'flac',
            sizeBytes: await f4.length(),
            durationMs: 5000,
            sampleRateHz: 48000,
            channels: 2,
            bitrateKbps: 0,
            modifiedAt: now,
          ),
        ];

        final filtered = library.filterAndSort(
          items,
          query: 'Master',
          formatFilter: 'FLAC',
          sort: LibrarySortOption.nameAsc,
        );
        expect(filtered.length, equals(1));

        final dupes = await library.findDuplicates(items);
        expect(dupes.length, greaterThanOrEqualTo(1));
        expect(dupes.first.items.length, equals(2));

        final renamedPath = await library.renameFile(items.last, 'Studio_Master');
        expect(renamedPath, isNotNull);
        expect(File(renamedPath!).existsSync(), isTrue);

        final updatedLast = AudioLibraryItem(
          filePath: renamedPath,
          fileName: p.basename(renamedPath),
          format: 'FLAC',
          codec: 'flac',
          sizeBytes: await File(renamedPath).length(),
          durationMs: 5000,
          sampleRateHz: 48000,
          channels: 2,
          bitrateKbps: 0,
          modifiedAt: now,
        );
        final movedCount = await library.organizeByFormat(
          tempDir.path,
          [items[0], items[1], items[2], updatedLast],
        );
        expect(movedCount, equals(4));
        expect(Directory(p.join(tempDir.path, 'MP3')).existsSync(), isTrue);
        expect(Directory(p.join(tempDir.path, 'FLAC')).existsSync(), isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
