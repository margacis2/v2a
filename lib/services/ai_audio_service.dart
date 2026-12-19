import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/conversion_config.dart';
import '../models/media_asset.dart';
import 'desktop_media_engine.dart';
import 'media_metadata_service.dart';
import 'media_repository.dart';
import 'native_bridge_ffi.dart';
import 'output_manager.dart';
import 'waveform_service.dart';

enum AiEnhancementStyle {
  none,
  studioVoice,
  podcastVoice,
  clearSpeech,
  naturalVoice,
  warmVoice,
}

enum AiNoisePreset {
  none,
  backgroundNoise,
  fanNoise,
  hissReduction,
  hum5060Hz,
  voiceDenoise,
}

class AiProcessingRequest {
  final MediaAsset source;
  final AiNoisePreset noisePreset;
  final AiEnhancementStyle voiceStyle;
  final double strength; // 0.0 .. 1.0
  final bool voiceClarity;
  final bool loudnessNormalize;
  final bool trimSilence;
  final bool declick;
  final AudioFormat outputFormat;

  const AiProcessingRequest({
    required this.source,
    this.noisePreset = AiNoisePreset.backgroundNoise,
    this.voiceStyle = AiEnhancementStyle.studioVoice,
    this.strength = 0.75,
    this.voiceClarity = true,
    this.loudnessNormalize = true,
    this.trimSilence = false,
    this.declick = false,
    this.outputFormat = AudioFormat.m4a,
  });
}

class AiProcessingResult {
  final bool success;
  final MediaAsset? outputAsset;
  final String? outputPath;
  final int elapsedMs;
  final String pipelineUsed;
  final List<double> beforePeaks;
  final List<double> afterPeaks;
  final String? errorMessage;

  const AiProcessingResult({
    required this.success,
    this.outputAsset,
    this.outputPath,
    required this.elapsedMs,
    required this.pipelineUsed,
    this.beforePeaks = const [],
    this.afterPeaks = const [],
    this.errorMessage,
  });
}

class AiAudioService {
  static final AiAudioService _instance = AiAudioService._internal();
  factory AiAudioService() => _instance;
  AiAudioService._internal();

  Future<AiProcessingResult> process(AiProcessingRequest req) async {
    final sw = Stopwatch()..start();
    final sourcePath = req.source.executableInputRef;
    if (sourcePath.isEmpty) {
      return const AiProcessingResult(
        success: false,
        elapsedMs: 0,
        pipelineUsed: 'None',
        errorMessage: 'Source media path is unavailable',
      );
    }

    final beforeWave = await WaveformService().extractWaveform(
      sourcePath,
      targetSampleCount: 160,
      sizeHint: req.source.sizeBytes,
    );

    final outDir = await OutputManager().getActiveOutputDirectory();
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }
    final base = p.basenameWithoutExtension(req.source.displayName);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final outPath = p.join(
      outDir.path,
      '${base}_enhanced_$stamp.${req.outputFormat.extension}',
    );
    final tempDir = await getTemporaryDirectory();
    final rawWav = p.join(tempDir.path, 'v2a_ai_in_$stamp.wav');
    final dspWav = p.join(tempDir.path, 'v2a_ai_out_$stamp.wav');

    try {
      final resolvedIn = await MediaMetadataService.resolveFfmpegInput(sourcePath);

      // Prefer Native C/C++ DSP WAV pipeline on Android when libv2a_dsp is loaded
      if (!kIsWeb && Platform.isAndroid && NativeBridgeFfi().isDspLoaded) {
        final decRc = await _runFfmpeg([
          '-y',
          '-i',
          resolvedIn,
          '-vn',
          '-ar',
          '48000',
          '-acodec',
          'pcm_s16le',
          rawWav,
        ]);
        if (decRc == 0 && await File(rawWav).exists()) {
          final cfg = _buildNativeDspConfig(req);
          final dspRc = await NativeBridgeFfi().processWavNative(
            inWavPath: rawWav,
            outWavPath: dspWav,
            config: cfg,
          );
          if (dspRc == 0 && await File(dspWav).exists()) {
            final postFilters = _buildFfmpegDenoiseFilter(req, includeEq: false);
            final encArgs = <String>[
              '-y',
              '-i',
              dspWav,
              if (postFilters.isNotEmpty) ...['-af', postFilters],
              ..._codecArgs(req.outputFormat),
              outPath,
            ];
            final encRc = await _runFfmpeg(encArgs);
            if (encRc == 0 && await File(outPath).exists()) {
              return await _finalizeResult(
                sw: sw,
                outPath: outPath,
                beforePeaks: beforeWave.peaks,
                pipeline: 'Native C++ NDK DSP + FFmpeg Spectral Denoise',
              );
            }
          }
        }
      }

      // Fallback / Desktop: Full FFmpeg spectral + EQ + dynamics pipeline
      final af = _buildFfmpegDenoiseFilter(req, includeEq: true);
      final args = <String>[
        '-y',
        '-i',
        resolvedIn,
        '-vn',
        if (af.isNotEmpty) ...['-af', af],
        ..._codecArgs(req.outputFormat),
        outPath,
      ];
      final rc = await _runFfmpeg(args);
      if (rc != 0 || !await File(outPath).exists()) {
        return AiProcessingResult(
          success: false,
          elapsedMs: sw.elapsedMilliseconds,
          pipelineUsed: 'FFmpeg Audio Pipeline',
          beforePeaks: beforeWave.peaks,
          errorMessage: 'FFmpeg enhancement failed (exit $rc)',
        );
      }

      return await _finalizeResult(
        sw: sw,
        outPath: outPath,
        beforePeaks: beforeWave.peaks,
        pipeline: 'FFmpeg Spectral Denoise + Dynamics',
      );
    } catch (e) {
      return AiProcessingResult(
        success: false,
        elapsedMs: sw.elapsedMilliseconds,
        pipelineUsed: 'Error',
        beforePeaks: beforeWave.peaks,
        errorMessage: e.toString(),
      );
    } finally {
      for (final f in [rawWav, dspWav]) {
        try {
          if (await File(f).exists()) await File(f).delete();
        } catch (_) {}
      }
    }
  }

  Future<AiProcessingResult> _finalizeResult({
    required Stopwatch sw,
    required String outPath,
    required List<double> beforePeaks,
    required String pipeline,
  }) async {
    final asset = await MediaRepository().registerGeneratedOutput(outPath);
    final afterWave = await WaveformService().extractWaveform(
      outPath,
      targetSampleCount: 160,
      sizeHint: asset?.sizeBytes,
    );
    sw.stop();
    return AiProcessingResult(
      success: true,
      outputAsset: asset,
      outputPath: outPath,
      elapsedMs: sw.elapsedMilliseconds,
      pipelineUsed: pipeline,
      beforePeaks: beforePeaks,
      afterPeaks: afterWave.peaks,
    );
  }

  NativeDspConfig _buildNativeDspConfig(AiProcessingRequest req) {
    double hp = 75.0;
    double clarity = req.voiceClarity ? 2.5 : 0.0;
    double warmth = 0.0;
    double comp = 2.0;

    switch (req.voiceStyle) {
      case AiEnhancementStyle.studioVoice:
        hp = 85.0;
        clarity += 2.5;
        warmth = 1.5;
        comp = 3.0;
      case AiEnhancementStyle.podcastVoice:
        hp = 100.0;
        clarity += 2.0;
        warmth = 2.5;
        comp = 4.0;
      case AiEnhancementStyle.clearSpeech:
        hp = 120.0;
        clarity += 4.0;
        warmth = -0.5;
        comp = 2.5;
      case AiEnhancementStyle.naturalVoice:
        hp = 70.0;
        comp = 1.8;
      case AiEnhancementStyle.warmVoice:
        hp = 75.0;
        warmth = 4.0;
        clarity -= 1.0;
        comp = 2.0;
      case AiEnhancementStyle.none:
        hp = req.noisePreset == AiNoisePreset.none ? 0.0 : 80.0;
        comp = 1.0;
    }

    return NativeDspConfig(
      enableRnnoise: false,
      highpassHz: hp,
      clarityDb: clarity.clamp(-12.0, 12.0),
      warmthDb: warmth.clamp(-12.0, 12.0),
      compressRatio: comp,
      normalizePeakDb: req.loudnessNormalize ? -1.0 : 0.0,
      trimSilence: req.trimSilence,
      silenceThresholdDb: -45.0,
    );
  }

  String _buildFfmpegDenoiseFilter(
    AiProcessingRequest req, {
    required bool includeEq,
  }) {
    final filters = <String>[];
    final nrDb = (6.0 + req.strength * 20.0).clamp(6.0, 26.0).toStringAsFixed(1);

    switch (req.noisePreset) {
      case AiNoisePreset.backgroundNoise:
      case AiNoisePreset.voiceDenoise:
        filters.add('afftdn=nr=$nrDb:nf=-30:tn=1');
      case AiNoisePreset.fanNoise:
        filters.add('highpass=f=110');
        filters.add('afftdn=nr=$nrDb:nf=-28:tn=1');
      case AiNoisePreset.hissReduction:
        filters.add('lowpass=f=11500');
        filters.add('afftdn=nr=$nrDb:nf=-35');
      case AiNoisePreset.hum5060Hz:
        filters.add('bandreject=f=50:width_type=h:w=8');
        filters.add('bandreject=f=60:width_type=h:w=8');
        filters.add('bandreject=f=120:width_type=h:w=10');
      case AiNoisePreset.none:
        break;
    }

    if (req.declick) {
      filters.add('adeclick');
    }

    if (includeEq) {
      switch (req.voiceStyle) {
        case AiEnhancementStyle.studioVoice:
          filters.add('highpass=f=85');
          filters.add('equalizer=f=180:t=q:w=1.0:g=1.5');
          filters.add('equalizer=f=3200:t=q:w=1.0:g=3.0');
          filters.add('acompressor=threshold=-18dB:ratio=3:attack=10:release=120');
        case AiEnhancementStyle.podcastVoice:
          filters.add('highpass=f=100');
          filters.add('equalizer=f=160:t=q:w=1.0:g=2.5');
          filters.add('equalizer=f=3500:t=q:w=1.0:g=2.5');
          filters.add('acompressor=threshold=-20dB:ratio=4:attack=8:release=100');
        case AiEnhancementStyle.clearSpeech:
          filters.add('highpass=f=120');
          filters.add('equalizer=f=3200:t=q:w=1.0:g=4.5');
          filters.add('acompressor=threshold=-18dB:ratio=2.5:attack=10:release=120');
        case AiEnhancementStyle.naturalVoice:
          filters.add('highpass=f=70');
          filters.add('acompressor=threshold=-16dB:ratio=1.8:attack=12:release=140');
        case AiEnhancementStyle.warmVoice:
          filters.add('highpass=f=75');
          filters.add('equalizer=f=180:t=q:w=0.9:g=4.0');
        case AiEnhancementStyle.none:
          if (req.voiceClarity) {
            filters.add('equalizer=f=3200:t=q:w=1.0:g=2.5');
          }
      }
      if (req.trimSilence) {
        filters.add(
            'silenceremove=start_periods=1:start_threshold=-45dB:stop_periods=-1:stop_duration=0.6:stop_threshold=-45dB');
      }
      if (req.loudnessNormalize) {
        filters.add('loudnorm=I=-16:TP=-1.5:LRA=11');
      }
    }

    return filters.join(',');
  }

  List<String> _codecArgs(AudioFormat fmt) {
    return switch (fmt) {
      AudioFormat.mp3 => ['-c:a', 'libmp3lame', '-b:a', '192k'],
      AudioFormat.aac => ['-c:a', 'aac', '-b:a', '192k'],
      AudioFormat.m4a => ['-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart'],
      AudioFormat.wav => ['-c:a', 'pcm_s16le'],
      AudioFormat.flac => ['-c:a', 'flac'],
      AudioFormat.ogg => ['-c:a', 'libvorbis', '-q:a', '5'],
      AudioFormat.opus => ['-c:a', 'libopus', '-b:a', '128k'],
      AudioFormat.aiff => ['-c:a', 'pcm_s16be'],
    };
  }

  Future<int> _runFfmpeg(List<String> args) async {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      await DesktopMediaEngine().initialize();
      final res = await Process.run(DesktopMediaEngine().ffmpegPath, args);
      return res.exitCode;
    }
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    return ReturnCode.isSuccess(rc) ? 0 : (rc?.getValue() ?? 1);
  }
}
