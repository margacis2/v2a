import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:v2a/models/app_info.dart';
import 'package:v2a/models/audio_processing_config.dart';
import 'package:v2a/models/conversion_config.dart';
import 'package:v2a/models/conversion_job.dart';
import 'package:v2a/models/media_asset.dart';
import 'package:v2a/services/audio_player_service.dart';
import 'package:v2a/services/conversion_engine.dart';
import 'package:v2a/services/github_update_service.dart';
import 'package:v2a/services/media_metadata_service.dart';
import 'package:v2a/services/media_repository.dart';
import 'package:v2a/services/output_manager.dart';
import 'package:v2a/services/storage_service.dart';
import 'package:v2a/services/waveform_service.dart';
import 'fixtures_mkv.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('V2A 2.0 Android device end-to-end verification', (tester) async {
    final cacheDir = await getTemporaryDirectory();
    final workDir = await Directory(
      p.join(cacheDir.path, 'v2a_device_e2e_${DateTime.now().millisecondsSinceEpoch}'),
    ).create(recursive: true);

    try {
      // 1. Native Android channels verification
      const updaterChannel = MethodChannel('com.v2a.converter/updater');
      final abis = await GitHubUpdateService().getDeviceAbis();
      expect(abis, isNotEmpty);

      final pkgInfo = await updaterChannel.invokeMapMethod<String, dynamic>('getInstalledPackageInfo');
      expect(pkgInfo, isNotNull);
      expect(pkgInfo!['packageName'], equals(AppInfo.androidApplicationId));

      final storageInfo = await StorageService().getDeviceStorageInfo();
      expect(storageInfo.isVerified, isTrue);
      expect(storageInfo.availableBytes, greaterThan(0));

      final thermal = await StorageService().getThermalStatus();
      expect(thermal, isNotEmpty);

      // 2. Write H.264 multi-track MKV fixture and probe via FFprobeKit
      final mkvFile = File(p.join(workDir.path, 'sample_multitrack.mkv'));
      await mkvFile.writeAsBytes(base64Decode(sampleMultiTrackMkvBase64));

      final metaService = MediaMetadataService();
      final media = await metaService.analyzeMediaFile(mkvFile.path);
      expect(media.isCorrupted, isFalse, reason: media.validationError);
      expect(media.audioTracks.length, equals(2));
      expect(media.hasVideo, isTrue);
      // Verify thumbnail extraction works on Android FFmpegKit build!
      expect(
        media.thumbnailPath != null && File(media.thumbnailPath!).existsSync(),
        isTrue,
        reason: 'Thumbnail extraction failed with current FFmpegKit build (missing mjpeg/h264/scale?)',
      );

      // 3. Test all 8 output formats + FFprobe output validation
      final engine = ConversionEngine();
      final outDir = (await OutputManager().getDefaultOutputDirectory()).path;
      String? playableM4aPath;

      for (final fmt in AudioFormat.values) {
        final job = ConversionJob(
          id: 'android_e2e_${fmt.name}',
          sourcePath: mkvFile.path,
          sourceFileName: 'sample_multitrack.mkv',
          sourceSizeBytes: media.sizeBytes,
          sourceDurationMs: media.duration.inMilliseconds,
          selectedAudioTrackIndex: media.audioTracks.first.index,
          audioStreamIndex: 0,
          selectedAudioCodec: media.audioTracks.first.codec,
          sourceChannels: media.audioTracks.first.channels,
          sourceSampleRateHz: media.audioTracks.first.sampleRate,
          format: fmt,
          mode: fmt.isLossless ? ConversionMode.lossless : ConversionMode.reEncode,
          preset: ConversionPreset.custom,
          bitrateKbps: fmt.isLossy ? 128 : fmt.defaultBitrate,
          sampleRateHz: fmt == AudioFormat.opus ? 48000 : 44100,
          channelMode: ChannelMode.stereo,
          requestedFileName: 'e2e_test_${fmt.name}_${DateTime.now().millisecondsSinceEpoch}',
          outputDirectory: workDir.path,
        );

        final res = await engine.executeConversion(
          job: job,
          onProgress: ({
            required double progress,
            required double speedRatio,
            required int currentTimeMs,
            required int elapsedSeconds,
            required int estimatedRemainingSeconds,
          }) {},
        );
        expect(res.success, isTrue, reason: 'Format ${fmt.label} failed: ${res.errorMessage}\n${res.diagnosticLog}');
        final valid = await metaService.validateConvertedOutput(res.outputPath);
        expect(valid.isValid, isTrue, reason: 'FFprobe failed for ${fmt.label}: ${valid.errorMessage}');
        if (fmt == AudioFormat.m4a) playableM4aPath = res.outputPath;
      }

      expect(playableM4aPath, isNotNull);

      // 4. Test fast stream copy (AAC -> M4A)
      final copyJob = ConversionJob(
        id: 'android_e2e_copy',
        sourcePath: playableM4aPath!,
        sourceFileName: 'source.m4a',
        sourceSizeBytes: File(playableM4aPath).lengthSync(),
        sourceDurationMs: 400,
        selectedAudioCodec: 'aac',
        format: AudioFormat.m4a,
        mode: ConversionMode.fastestCompatible,
        preset: ConversionPreset.fastestCompatible,
        sampleRateHz: 0,
        requestedFileName: 'e2e_copied',
        outputDirectory: workDir.path,
      );
      final copyRes = await engine.executeConversion(
        job: copyJob,
        onProgress: ({
          required double progress,
          required double speedRatio,
          required int currentTimeMs,
          required int elapsedSeconds,
          required int estimatedRemainingSeconds,
        }) {},
      );
      expect(copyRes.success, isTrue, reason: copyRes.errorMessage);
      expect(copyRes.processingMethod, contains('Stream Copy'));

      // 5. Test track #2 + 10-band EQ + bass/treble + afftdn + loudnorm + silenceremove + afade
      final dspJob = ConversionJob(
        id: 'android_e2e_dsp',
        sourcePath: mkvFile.path,
        sourceFileName: 'sample_multitrack.mkv',
        sourceSizeBytes: media.sizeBytes,
        sourceDurationMs: media.duration.inMilliseconds,
        selectedAudioTrackIndex: media.audioTracks[1].index,
        audioStreamIndex: media.audioTracks[1].audioStreamIndex,
        selectedAudioCodec: media.audioTracks[1].codec,
        format: AudioFormat.mp3,
        mode: ConversionMode.reEncode,
        preset: ConversionPreset.custom,
        bitrateKbps: 160,
        sampleRateHz: 44100,
        channelMode: ChannelMode.mono,
        normalizeLoudness: true,
        fadeInSec: 0.1,
        fadeOutSec: 0.1,
        processing: const AudioProcessingConfig(
          equalizerEnabled: true,
          eqBandsDb: [2, 0, -1, 0, 2, 0, 0, 2, 0, 0],
          bassGainDb: 2.0,
          trebleGainDb: 1.0,
          noiseReductionEnabled: true,
          noiseReductionStrength: 0.4,
        ),
        requestedFileName: 'e2e_dsp_mp3',
        outputDirectory: workDir.path,
      );
      final dspRes = await engine.executeConversion(
        job: dspJob,
        onProgress: ({
          required double progress,
          required double speedRatio,
          required int currentTimeMs,
          required int elapsedSeconds,
          required int estimatedRemainingSeconds,
        }) {},
      );
      expect(dspRes.success, isTrue, reason: 'DSP filter pipeline failed: ${dspRes.errorMessage}\n${dspRes.diagnosticLog}');

      // 6. Waveform extraction + lossless tag editing
      final wave = await WaveformService().extractWaveform(dspRes.outputPath, targetSampleCount: 64);
      expect(wave.isAuthentic, isTrue, reason: wave.errorMessage);
      expect(wave.peaks.length, greaterThan(10));

      final tagged = await engine.updateAudioMetadataLossless(
        sourcePath: playableM4aPath,
        metadata: const AudioMetadataTags(title: 'Android Device Test', artist: 'V2A Studio Artist'),
        outputDirectory: workDir.path,
        outputBaseName: 'e2e_tagged',
        replaceOriginal: false,
      );
      expect(tagged.success, isTrue, reason: tagged.errorMessage);
      final probedTags = await metaService.analyzeMediaFile(tagged.outputPath);
      expect(probedTags.embeddedTags?.title, equals('Android Device Test'));
      expect(probedTags.embeddedTags?.artist, equals('V2A Studio Artist'));

      // 7. Audio player initialization & playback test on device
      final player = AudioPlayerService();
      await player.init();
      final playing = await player.playSingleFile(playableM4aPath);
      expect(playing, isTrue);
      await player.stop();

      // 8. Centralized MediaRepository: Video vs Audio separation, dedup & DB survival
      final repo = MediaRepository();
      await repo.init(autoScanIfPermitted: false);
      final videoAsset = await repo.importUriOrPath(
        contentUri: mkvFile.path,
        filePath: mkvFile.path,
        displayName: 'sample_multitrack.mkv',
        sourceLocation: MediaSourceLocation.filesystem,
        analyzeNow: true,
      );
      expect(videoAsset, isNotNull);
      expect(videoAsset!.category, equals(MediaCategory.video));
      expect(repo.videos.any((v) => v.id == videoAsset.id), isTrue);
      expect(repo.audios.any((a) => a.id == videoAsset.id), isFalse);

      // Re-importing same file deduplicates cleanly to identical canonical ID
      final dedupAsset = await repo.importUriOrPath(
        contentUri: mkvFile.path,
        filePath: mkvFile.path,
        analyzeNow: false,
      );
      expect(dedupAsset?.id, equals(videoAsset.id));

      // Generated extracted audio registers strictly into Audio Library
      final audioAsset = await repo.registerGeneratedOutput(playableM4aPath);
      expect(audioAsset, isNotNull);
      expect(audioAsset!.category, equals(MediaCategory.audio));
      expect(repo.audios.any((a) => a.id == audioAsset.id), isTrue);
      expect(repo.videos.any((v) => v.id == audioAsset.id), isFalse);

      // Permission bridge sanity check on Android device
      final permStatus = await repo.refreshPermissionStatus();
      expect(permStatus.sdkInt, greaterThanOrEqualTo(24));

      // Clean up test assets from DB so user library stays clean
      await repo.removeAsset(videoAsset.id, deletePhysicalFile: false);
      await repo.removeAsset(audioAsset.id, deletePhysicalFile: false);

      // Suppress unused warning while asserting directory resolved
      expect(outDir, isNotEmpty);
    } finally {
      if (await workDir.exists()) {
        await workDir.delete(recursive: true);
      }
    }
  });
}
