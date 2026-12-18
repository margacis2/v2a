import 'package:flutter_test/flutter_test.dart';
import 'package:v2a/models/audio_processing_config.dart';
import 'package:v2a/models/conversion_config.dart';
import 'package:v2a/models/conversion_job.dart';
import 'package:v2a/services/conversion_engine.dart';
import 'package:v2a/services/conversion_planner.dart';

ConversionJob _job({
  AudioFormat format = AudioFormat.m4a,
  ConversionMode mode = ConversionMode.fastestCompatible,
  ConversionPreset preset = ConversionPreset.fastestCompatible,
  String sourceCodec = 'aac',
  int sourceChannels = 2,
  int sourceSampleRate = 48000,
  int bitrate = 192,
  int sampleRate = 0,
  bool vbr = false,
  ChannelMode channelMode = ChannelMode.keepOriginal,
  double volumeGainDb = 0.0,
  bool normalizeLoudness = false,
  int trimStartMs = 0,
  int trimEndMs = 0,
  int durationMs = 60000,
  double fadeInSec = 0.0,
  double fadeOutSec = 0.0,
  bool trimSilence = false,
  AudioProcessingConfig processing = const AudioProcessingConfig(),
}) {
  return ConversionJob(
    id: 'plan-test',
    sourcePath: '/tmp/in.mkv',
    sourceFileName: 'in.mkv',
    sourceSizeBytes: 1024000,
    sourceDurationMs: durationMs,
    selectedAudioCodec: sourceCodec,
    sourceChannels: sourceChannels,
    sourceSampleRateHz: sourceSampleRate,
    format: format,
    mode: mode,
    preset: preset,
    bitrateKbps: bitrate,
    sampleRateHz: sampleRate,
    channelMode: channelMode,
    vbrEnabled: vbr,
    volumeGainDb: volumeGainDb,
    normalizeLoudness: normalizeLoudness,
    trimStartMs: trimStartMs,
    trimEndMs: trimEndMs,
    fadeInSec: fadeInSec,
    fadeOutSec: fadeOutSec,
    trimSilence: trimSilence,
    processing: processing,
    requestedFileName: 'out.${format.extension}',
    outputDirectory: '/tmp',
  );
}

void main() {
  group('SmartConversionPlanner', () {
    test('allows stream copy only when container and codec match and no DSP is active', () {
      expect(SmartConversionPlanner.isStreamCopyCompatible('aac', AudioFormat.m4a), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('aac', AudioFormat.aac), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('mp3', AudioFormat.mp3), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('opus', AudioFormat.ogg), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('opus', AudioFormat.opus), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('vorbis', AudioFormat.ogg), isTrue);
      expect(SmartConversionPlanner.isStreamCopyCompatible('flac', AudioFormat.flac), isTrue);

      // Incompatible pairings must NEVER stream-copy
      expect(SmartConversionPlanner.isStreamCopyCompatible('vorbis', AudioFormat.mp3), isFalse);
      expect(SmartConversionPlanner.isStreamCopyCompatible('aac', AudioFormat.mp3), isFalse);
      expect(SmartConversionPlanner.isStreamCopyCompatible('pcm_s16le', AudioFormat.flac), isFalse);
      expect(SmartConversionPlanner.isStreamCopyCompatible('opus', AudioFormat.m4a), isFalse);

      final copyPlan = SmartConversionPlanner.plan(
        _job(format: AudioFormat.m4a, sourceCodec: 'aac'),
      );
      expect(copyPlan.useStreamCopy, isTrue);
      expect(copyPlan.method, equals(ProcessingMethod.fastStreamCopy));

      final eqDisablesCopy = SmartConversionPlanner.plan(
        _job(
          format: AudioFormat.m4a,
          sourceCodec: 'aac',
          processing: const AudioProcessingConfig(bassGainDb: 4.0),
        ),
      );
      expect(eqDisablesCopy.useStreamCopy, isFalse);
      expect(eqDisablesCopy.filterChain, isNotEmpty);
    });

    test('computes fade-out start relative to trimmed clip duration', () {
      final plan = SmartConversionPlanner.plan(
        _job(
          format: AudioFormat.mp3,
          mode: ConversionMode.reEncode,
          trimStartMs: 10000,
          trimEndMs: 25000, // 15.0s trimmed clip inside 60s file
          durationMs: 60000,
          fadeInSec: 1.5,
          fadeOutSec: 2.0,
        ),
      );
      expect(plan.filterChain, contains('afade=t=in:ss=0:d=1.50'));
      // Must start fade-out at 13.00s (15.0 - 2.0), NOT 58.0s!
      expect(plan.filterChain, contains('afade=t=out:st=13.00:d=2.00'));
    });

    test('enforces Opus sample rate constraints and MP3 channel cap', () {
      final opusPlan = SmartConversionPlanner.plan(
        _job(
          format: AudioFormat.opus,
          mode: ConversionMode.reEncode,
          sampleRate: 44100, // Invalid for libopus
        ),
      );
      expect(opusPlan.effectiveSampleRateHz, equals(48000));
      expect(opusPlan.warnings.join(' '), contains('48000 Hz'));

      final mp3Surround = SmartConversionPlanner.plan(
        _job(
          format: AudioFormat.mp3,
          mode: ConversionMode.reEncode,
          sourceChannels: 6,
          channelMode: ChannelMode.keepOriginal,
        ),
      );
      expect(mp3Surround.effectiveChannels, equals(2));
      expect(mp3Surround.warnings.join(' '), contains('Stereo'));
    });

    test('builds complete FFmpeg DSP filter chain and VBR args cleanly', () {
      final engine = ConversionEngine();
      final job = _job(
        format: AudioFormat.mp3,
        mode: ConversionMode.reEncode,
        preset: ConversionPreset.bestQuality,
        bitrate: 0, // tests fallback bug fix: should NOT emit -b:a 0k!
        vbr: true,
        processing: AudioProcessingConfig(
          equalizerEnabled: true,
          eqBandsDb: const [3, 0, -2, 0, 0, 2, 0, 0, 4, 0],
          bassGainDb: 2.5,
          trebleGainDb: -1.5,
          noiseReductionEnabled: true,
          noiseReductionStrength: 0.5,
          channelMapping: ChannelMappingMode.swapChannels,
        ),
      );

      final args = engine.buildCommandArgumentsForTesting(
        job: job,
        tempOutputPath: '/tmp/out.mp3',
      );

      expect(args, contains('-q:a'));
      expect(args, isNot(contains('0k')));
      final afIdx = args.indexOf('-af');
      expect(afIdx, isNonNegative);
      final af = args[afIdx + 1];
      expect(af, contains('equalizer=f=31'));
      expect(af, contains('bass=g=2.5'));
      expect(af, contains('treble=g=-1.5'));
      expect(af, contains('afftdn=nf='));
      expect(af, contains('pan=stereo|c0=c1|c1=c0'));
    });
  });
}
