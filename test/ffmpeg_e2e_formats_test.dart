import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v2a/models/audio_processing_config.dart';
import 'package:v2a/models/conversion_config.dart';
import 'package:v2a/models/conversion_job.dart';
import 'package:v2a/services/audio_editor_controller.dart';
import 'package:v2a/services/audio_editor_export_service.dart';
import 'package:v2a/services/conversion_engine.dart';
import 'package:v2a/services/desktop_media_engine.dart';
import 'package:v2a/services/media_metadata_service.dart';
import 'package:v2a/services/waveform_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String multiTrackMkv;
  late String aacM4aSource;
  late String mergeSourceA;
  late String mergeSourceB;
  late String corruptedFile;
  late bool ffmpegAvailable;

  final desktopEngine = DesktopMediaEngine();
  final engine = ConversionEngine();
  final metaService = MediaMetadataService();
  final waveformService = WaveformService();
  final editorExport = AudioEditorExportService();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('v2a_ffmpeg_e2e_');
    ffmpegAvailable = await desktopEngine.initialize();
    if (!ffmpegAvailable) return;

    multiTrackMkv = p.join(tempDir.path, 'multi_track.mkv');
    aacM4aSource = p.join(tempDir.path, 'sample_aac.m4a');
    mergeSourceA = p.join(tempDir.path, 'part_a.wav');
    mergeSourceB = p.join(tempDir.path, 'part_b.wav');
    corruptedFile = p.join(tempDir.path, 'corrupted.mp4');

    // Generate 1.5s multi-track video+audio MKV
    final resMkv = await Process.run(desktopEngine.ffmpegPath, [
      '-y',
      '-f', 'lavfi', '-i', 'color=c=blue:s=320x180:d=1.5',
      '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=1.5',
      '-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=48000:duration=1.5',
      '-map', '0:v', '-map', '1:a', '-map', '2:a',
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
      '-c:a', 'aac', '-ac', '2',
      '-metadata:s:a:0', 'language=eng',
      '-metadata:s:a:1', 'language=spa',
      '-metadata', 'title=V2A MultiTrack Test',
      multiTrackMkv,
    ]);
    expect(resMkv.exitCode, equals(0), reason: 'Failed generating multi_track.mkv: ${resMkv.stderr}');

    // Generate AAC M4A source for stream copy verification
    final resAac = await Process.run(desktopEngine.ffmpegPath, [
      '-y',
      '-f', 'lavfi', '-i', 'sine=frequency=523:sample_rate=48000:duration=1.2',
      '-c:a', 'aac', '-b:a', '192k', '-ac', '2',
      aacM4aSource,
    ]);
    expect(resAac.exitCode, equals(0));

    // Generate two short WAVs for merge testing
    for (final item in [
      (mergeSourceA, 440),
      (mergeSourceB, 660),
    ]) {
      final resWav = await Process.run(desktopEngine.ffmpegPath, [
        '-y',
        '-f', 'lavfi', '-i', 'sine=frequency=${item.$2}:sample_rate=44100:duration=0.6',
        item.$1,
      ]);
      expect(resWav.exitCode, equals(0));
    }

    await File(corruptedFile).writeAsBytes(List.generate(512, (i) => (i * 19) % 256));
  });

  tearDownAll(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Converts and FFprobe-validates all 8 supported audio formats', () async {
    if (!ffmpegAvailable) {
      markTestSkipped('FFmpeg binary unavailable in PATH');
      return;
    }

    final media = await metaService.analyzeMediaFile(multiTrackMkv);
    expect(media.isCorrupted, isFalse);
    expect(media.audioTracks.length, equals(2));

    for (final fmt in AudioFormat.values) {
      final job = ConversionJob(
        id: 'fmt_${fmt.name}',
        sourcePath: multiTrackMkv,
        sourceFileName: 'multi_track.mkv',
        sourceSizeBytes: media.sizeBytes,
        sourceDurationMs: media.duration.inMilliseconds,
        selectedAudioTrackIndex: media.audioTracks.first.index,
        audioStreamIndex: 0,
        selectedAudioCodec: media.audioTracks.first.codec,
        sourceChannels: 2,
        sourceSampleRateHz: 48000,
        format: fmt,
        mode: fmt.isLossless ? ConversionMode.lossless : ConversionMode.reEncode,
        preset: ConversionPreset.custom,
        bitrateKbps: fmt.isLossy ? 128 : fmt.defaultBitrate,
        sampleRateHz: fmt == AudioFormat.opus ? 48000 : 44100,
        channelMode: ChannelMode.stereo,
        requestedFileName: 'out_${fmt.name}',
        outputDirectory: tempDir.path,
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

      expect(res.success, isTrue, reason: '${fmt.label} failed: ${res.errorMessage}');
      expect(File(res.outputPath).existsSync(), isTrue);
      expect(File(res.outputPath).lengthSync(), greaterThan(0));

      final validation = await metaService.validateConvertedOutput(res.outputPath);
      expect(validation.isValid, isTrue, reason: 'FFprobe rejected ${fmt.label}: ${validation.errorMessage}');
    }
  });

  test('Performs fast stream copy, multi-track selection, EQ/DSP filters, trim & merge', () async {
    if (!ffmpegAvailable) {
      markTestSkipped('FFmpeg binary unavailable in PATH');
      return;
    }

    // 1. Stream Copy AAC -> M4A
    final aacMedia = await metaService.analyzeMediaFile(aacM4aSource);
    final copyJob = ConversionJob(
      id: 'stream_copy_m4a',
      sourcePath: aacM4aSource,
      sourceFileName: 'sample_aac.m4a',
      sourceSizeBytes: aacMedia.sizeBytes,
      sourceDurationMs: aacMedia.duration.inMilliseconds,
      selectedAudioCodec: 'aac',
      format: AudioFormat.m4a,
      mode: ConversionMode.fastestCompatible,
      preset: ConversionPreset.fastestCompatible,
      sampleRateHz: 0,
      requestedFileName: 'stream_copied',
      outputDirectory: tempDir.path,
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
    expect(copyRes.success, isTrue);
    expect(copyRes.processingMethod, contains('Stream Copy'));

    // 2. Track #2 (Spanish 880Hz) + Mono + Sample Rate + 10-band EQ + Loudnorm + Noise Reduction
    final mkvMedia = await metaService.analyzeMediaFile(multiTrackMkv);
    final dspJob = ConversionJob(
      id: 'dsp_track2',
      sourcePath: multiTrackMkv,
      sourceFileName: 'multi_track.mkv',
      sourceSizeBytes: mkvMedia.sizeBytes,
      sourceDurationMs: mkvMedia.duration.inMilliseconds,
      selectedAudioTrackIndex: mkvMedia.audioTracks[1].index,
      audioStreamIndex: mkvMedia.audioTracks[1].audioStreamIndex,
      selectedAudioCodec: 'aac',
      sourceChannels: 2,
      sourceSampleRateHz: 48000,
      format: AudioFormat.mp3,
      mode: ConversionMode.reEncode,
      preset: ConversionPreset.custom,
      bitrateKbps: 160,
      sampleRateHz: 22050,
      channelMode: ChannelMode.mono,
      normalizeLoudness: true,
      processing: const AudioProcessingConfig(
        equalizerEnabled: true,
        eqBandsDb: [2, 0, -1, 0, 2, 0, 0, 3, 0, 0],
        bassGainDb: 2.0,
        trebleGainDb: 1.5,
        noiseReductionEnabled: true,
        noiseReductionStrength: 0.4,
      ),
      requestedFileName: 'dsp_out',
      outputDirectory: tempDir.path,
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
    expect(dspRes.success, isTrue, reason: dspRes.errorMessage);
    final dspProbe = await metaService.validateConvertedOutput(dspRes.outputPath);
    expect(dspProbe.isValid, isTrue);
    expect(dspProbe.probedFile?.primaryAudioTrack?.channels, equals(1));
    expect(dspProbe.probedFile?.primaryAudioTrack?.sampleRate, equals(22050));

    // 3. Trim & fades via AudioEditorExportService
    final trimRes = await editorExport.exportSingleRegion(
      sourcePath: aacM4aSource,
      outputDirectory: tempDir.path,
      baseName: 'trimmed_clip',
      format: AudioFormat.mp3,
      region: const AudioRegion(
        id: 'r1',
        label: 'Region 1',
        startMs: 100,
        endMs: 900,
        fadeInSec: 0.2,
        fadeOutSec: 0.2,
      ),
    );
    expect(trimRes.success, isTrue, reason: trimRes.errorMessage);

    // 4. Merge multiple audio files
    final mergeRes = await editorExport.mergeAudioFiles(
      filePaths: [mergeSourceA, mergeSourceB],
      outputDirectory: tempDir.path,
      baseName: 'merged_tracks',
      format: AudioFormat.wav,
    );
    expect(mergeRes.success, isTrue, reason: mergeRes.errorMessage);
    final mergedMedia = await metaService.analyzeMediaFile(mergeRes.outputPath);
    expect(mergedMedia.duration.inMilliseconds, greaterThanOrEqualTo(1000));
  });

  test('Edits metadata losslessly, extracts authentic waveforms, and rejects corrupted media', () async {
    if (!ffmpegAvailable) {
      markTestSkipped('FFmpeg binary unavailable in PATH');
      return;
    }

    // 1. Lossless metadata edit without overwriting original
    final tagRes = await engine.updateAudioMetadataLossless(
      sourcePath: aacM4aSource,
      metadata: const AudioMetadataTags(
        title: 'Studio Title v2',
        artist: 'V2A Studio Artist',
        album: 'V2A Suite',
        genre: 'Electronic',
        year: '2026',
        trackNumber: '3',
      ),
      outputDirectory: tempDir.path,
      outputBaseName: 'tagged_copy',
      replaceOriginal: false,
    );
    expect(tagRes.success, isTrue, reason: tagRes.errorMessage);
    expect(File(aacM4aSource).existsSync(), isTrue);

    final taggedProbe = await metaService.analyzeMediaFile(tagRes.outputPath);
    expect(taggedProbe.embeddedTags?.title, equals('Studio Title v2'));
    expect(taggedProbe.embeddedTags?.artist, equals('V2A Studio Artist'));

    // 2. Real waveform extraction (real amplitude check) vs corrupted file rejection
    final realWave = await waveformService.extractWaveform(mergeSourceA, targetSampleCount: 120);
    expect(realWave.isAuthentic, isTrue);
    expect(realWave.peaks.length, greaterThan(20));
    // FFmpeg `sine` source defaults to ~0.125 amplitude (-18 dBFS), proving non-synthetic PCM decode
    expect(realWave.peaks.any((v) => v > 0.08), isTrue);

    final badWave = await waveformService.extractWaveform(corruptedFile, targetSampleCount: 120);
    expect(badWave.isAuthentic, isFalse);

    // 3. Corrupted media conversion must fail honestly and never leave valid output
    final badJob = ConversionJob(
      id: 'bad_media_job',
      sourcePath: corruptedFile,
      sourceFileName: 'corrupted.mp4',
      sourceSizeBytes: 512,
      sourceDurationMs: 0,
      format: AudioFormat.mp3,
      mode: ConversionMode.reEncode,
      requestedFileName: 'should_not_exist',
      outputDirectory: tempDir.path,
    );
    final badRes = await engine.executeConversion(
      job: badJob,
      onProgress: ({
        required double progress,
        required double speedRatio,
        required int currentTimeMs,
        required int elapsedSeconds,
        required int estimatedRemainingSeconds,
      }) {},
    );
    expect(badRes.success, isFalse);
    expect(badRes.errorMessage, isNotNull);
  });
}
