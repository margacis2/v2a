import 'dart:io';
import '../models/audio_processing_config.dart';
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';

enum ProcessingMethod {
  fastStreamCopy(
    'Fast Stream Copy',
    'Direct audio stream copy without re-encoding (0% quality loss)',
  ),
  losslessConversion(
    'Lossless Conversion',
    'Uncompressed or bit-perfect lossless encoding',
  ),
  highQualityEncoding(
    'High-Quality Encoding',
    'High-bitrate or transparent audio re-encoding',
  ),
  standardEncoding(
    'Standard Encoding',
    'Balanced compressed audio re-encoding',
  );

  final String label;
  final String description;
  const ProcessingMethod(this.label, this.description);
}

class ConversionPlan {
  final ProcessingMethod method;
  final bool useStreamCopy;
  final String encoder;
  final int effectiveBitrateKbps;
  final int effectiveSampleRateHz;
  final int? effectiveChannels;
  final List<String> filterChain;
  final String reason;
  final List<String> warnings;

  const ConversionPlan({
    required this.method,
    required this.useStreamCopy,
    required this.encoder,
    required this.effectiveBitrateKbps,
    required this.effectiveSampleRateHz,
    required this.effectiveChannels,
    required this.filterChain,
    required this.reason,
    this.warnings = const [],
  });
}

class SmartConversionPlanner {
  SmartConversionPlanner._();

  static const List<int> opusValidRates = [8000, 12000, 16000, 24000, 48000];

  /// Checks if [sourceCodec] can be stream-copied directly into [targetFormat].
  static bool isStreamCopyCompatible(
    String sourceCodec,
    AudioFormat targetFormat,
  ) {
    final src = sourceCodec.toLowerCase().trim();
    if (src.isEmpty || src == 'unknown') return false;

    switch (targetFormat) {
      case AudioFormat.aac:
        return src == 'aac';
      case AudioFormat.m4a:
        return src == 'aac' || src == 'alac';
      case AudioFormat.mp3:
        return src == 'mp3';
      case AudioFormat.opus:
        return src == 'opus';
      case AudioFormat.ogg:
        return src == 'vorbis' || src == 'opus';
      case AudioFormat.flac:
        return src == 'flac';
      case AudioFormat.wav:
        return src.startsWith('pcm_s') && src.endsWith('le') ||
            src == 'pcm_u8' ||
            src == 'pcm_f32le';
      case AudioFormat.aiff:
        return src == 'pcm_s16be' ||
            src == 'pcm_s24be' ||
            src == 'pcm_s32be';
    }
  }

  /// Creates an optimal, verified conversion execution plan for [job].
  static ConversionPlan plan(
    ConversionJob job, {
    Set<String>? supportedFilters,
    Set<String>? supportedEncoders,
  }) {
    final warnings = <String>[];
    final sourceCodec = job.selectedAudioCodec.toLowerCase().trim();
    final hasArtworkFile = job.metadata.artworkPath != null &&
        job.metadata.artworkPath!.trim().isNotEmpty &&
        File(job.metadata.artworkPath!).existsSync();

    final hasFilterOverrides = job.volumeGainDb.abs() >= 0.05 ||
        job.normalizeLoudness ||
        job.fadeInSec > 0.0 ||
        job.fadeOutSec > 0.0 ||
        job.trimSilence ||
        job.processing.hasAnyProcessing;

    final wantsSampleRateChange = job.sampleRateHz > 0 &&
        (job.sourceSampleRateHz <= 0 ||
            job.sampleRateHz != job.sourceSampleRateHz);

    final wantsChannelChange = job.channelMode != ChannelMode.keepOriginal &&
        (job.sourceChannels <= 0 ||
            job.channelMode.channelCount != job.sourceChannels);

    final streamCopyPossible =
        isStreamCopyCompatible(sourceCodec, job.format);

    final canUseStreamCopy =
        job.mode == ConversionMode.fastestCompatible &&
            streamCopyPossible &&
            !hasFilterOverrides &&
            !wantsSampleRateChange &&
            !wantsChannelChange &&
            (!hasArtworkFile || job.format.supportsArtwork);

    if (canUseStreamCopy) {
      return ConversionPlan(
        method: ProcessingMethod.fastStreamCopy,
        useStreamCopy: true,
        encoder: 'copy',
        effectiveBitrateKbps: 0,
        effectiveSampleRateHz: 0,
        effectiveChannels: null,
        filterChain: const [],
        reason:
            'Compatible ${sourceCodec.toUpperCase()} stream -> ${job.format.extension.toUpperCase()} via direct stream copy',
        warnings: warnings,
      );
    }

    if (job.mode == ConversionMode.fastestCompatible && !streamCopyPossible) {
      warnings.add(
        'Source codec (${sourceCodec.isEmpty ? "unknown" : sourceCodec.toUpperCase()}) is incompatible with ${job.format.label} stream copy; re-encoding safely.',
      );
    }

    // Warn when transcoding a lossy source to a lossless container
    if (job.format.isLossless &&
        sourceCodec.isNotEmpty &&
        !_isLosslessCodec(sourceCodec)) {
      warnings.add(
        'Source is lossy (${sourceCodec.toUpperCase()}); ${job.format.label} preserves current audio without restoring discarded frequencies.',
      );
    }

    // Resolve safe bitrate (never allow 0k for lossy encoders)
    int effectiveBitrate = job.bitrateKbps;
    if (job.format.isLossy && effectiveBitrate <= 0) {
      effectiveBitrate = job.format.defaultBitrate;
    }

    // Resolve safe sample rate (Opus strictly allows 8/12/16/24/48 kHz)
    int effectiveSampleRate = job.sampleRateHz;
    if (job.format == AudioFormat.opus &&
        effectiveSampleRate > 0 &&
        !opusValidRates.contains(effectiveSampleRate)) {
      warnings.add(
        'Opus requires 8/12/16/24/48 kHz; adjusted from $effectiveSampleRate Hz to 48000 Hz.',
      );
      effectiveSampleRate = 48000;
    }

    // Resolve channel layout & MP3 >2ch constraint
    int? effectiveChannels = job.channelMode.channelCount;
    final proc = job.processing;
    if (proc.channelMapping == ChannelMappingMode.leftChannelOnly ||
        proc.channelMapping == ChannelMappingMode.rightChannelOnly ||
        proc.channelMapping == ChannelMappingMode.monoFold) {
      effectiveChannels = 1;
    } else if (proc.channelMapping == ChannelMappingMode.stereoMix ||
        proc.channelMapping == ChannelMappingMode.swapChannels) {
      effectiveChannels = 2;
    } else if (effectiveChannels == null &&
        job.format == AudioFormat.mp3 &&
        job.sourceChannels > 2) {
      effectiveChannels = 2;
      warnings.add(
        'MP3 supports up to 2 channels; ${job.sourceChannels}ch audio will downmix cleanly to Stereo.',
      );
    } else if (effectiveChannels != null &&
        effectiveChannels > 2 &&
        job.format == AudioFormat.mp3) {
      effectiveChannels = 2;
      warnings.add(
        'MP3 does not support ${job.channelMode.label}; clamped to Stereo (2 ch).',
      );
    }

    // Build ordered filter chain with compatibility checks
    final filters = _buildFilterChain(
      job: job,
      supportedFilters: supportedFilters,
      warnings: warnings,
    );

    final encoder = _resolveEncoder(
      job.format,
      supportedEncoders: supportedEncoders,
      warnings: warnings,
    );

    final ProcessingMethod method;
    final String reason;
    if (job.format.isLossless) {
      method = ProcessingMethod.losslessConversion;
      reason = 'Encoding with ${job.format.label} ($encoder)';
    } else if (effectiveBitrate >= 224 ||
        (job.format == AudioFormat.opus && effectiveBitrate >= 128) ||
        (job.vbrEnabled && job.vbrQuality <= 2)) {
      method = ProcessingMethod.highQualityEncoding;
      reason =
          'High-quality ${job.format.label} encoding (${job.vbrEnabled ? "VBR q${job.vbrQuality}" : "$effectiveBitrate kbps"})';
    } else {
      method = ProcessingMethod.standardEncoding;
      reason =
          'Standard ${job.format.label} encoding (${job.vbrEnabled ? "VBR q${job.vbrQuality}" : "$effectiveBitrate kbps"})';
    }

    return ConversionPlan(
      method: method,
      useStreamCopy: false,
      encoder: encoder,
      effectiveBitrateKbps: effectiveBitrate,
      effectiveSampleRateHz: effectiveSampleRate,
      effectiveChannels: effectiveChannels,
      filterChain: filters,
      reason: reason,
      warnings: warnings,
    );
  }

  static bool _isLosslessCodec(String codec) {
    return codec.contains('flac') ||
        codec.contains('pcm') ||
        codec.contains('alac') ||
        codec.contains('wavpack') ||
        codec.contains('ape') ||
        codec.contains('tta');
  }

  static String _resolveEncoder(
    AudioFormat format, {
    Set<String>? supportedEncoders,
    required List<String> warnings,
  }) {
    final preferred = format.ffmpegCodec;
    if (supportedEncoders == null || supportedEncoders.isEmpty) {
      return preferred;
    }
    if (supportedEncoders.contains(preferred)) {
      return preferred;
    }
    // Safe fallback encoders if a minimal build lacks an external lib
    if (format == AudioFormat.opus && supportedEncoders.contains('opus')) {
      warnings.add('Using built-in experimental opus encoder fallback.');
      return 'opus';
    }
    if (format == AudioFormat.ogg && supportedEncoders.contains('vorbis')) {
      warnings.add('Using built-in vorbis encoder fallback.');
      return 'vorbis';
    }
    return preferred;
  }

  static List<String> _buildFilterChain({
    required ConversionJob job,
    Set<String>? supportedFilters,
    required List<String> warnings,
  }) {
    final filters = <String>[];
    bool hasFilter(String name) =>
        supportedFilters == null ||
        supportedFilters.isEmpty ||
        supportedFilters.contains(name);

    final proc = job.processing;

    // 1. Channel mapping
    switch (proc.channelMapping) {
      case ChannelMappingMode.none:
      case ChannelMappingMode.monoFold:
      case ChannelMappingMode.stereoMix:
        // Handled cleanly via -ac 1 / -ac 2 without risking channel index mismatches
        break;
      case ChannelMappingMode.leftChannelOnly:
        if (hasFilter('pan')) {
          filters.add('pan=mono|c0=c0');
        }
        break;
      case ChannelMappingMode.rightChannelOnly:
        if (hasFilter('pan')) {
          if (job.sourceChannels >= 2) {
            filters.add('pan=mono|c0=c1');
          } else {
            filters.add('pan=mono|c0=c0');
            warnings.add('Source is mono; right-channel extract mapped c0.');
          }
        }
        break;
      case ChannelMappingMode.swapChannels:
        if (hasFilter('pan') && job.sourceChannels >= 2) {
          filters.add('pan=stereo|c0=c1|c1=c0');
        }
        break;
    }

    // 2. Noise reduction
    if (proc.noiseReductionEnabled) {
      if (hasFilter('afftdn')) {
        final nf = (-15 - (proc.noiseReductionStrength * 25)).round().clamp(-45, -10);
        filters.add('afftdn=nf=$nf');
      } else if (hasFilter('highpass') && hasFilter('lowpass')) {
        filters.add('highpass=f=85,lowpass=f=14000');
        warnings.add('afftdn unavailable; applied speech band-pass noise filter.');
      } else {
        warnings.add('Noise reduction filters unavailable in this FFmpeg build.');
      }
    }

    // 3. 10-Band Equalizer
    if (proc.hasActiveEqualizer) {
      final bands = proc.normalizedBands;
      if (hasFilter('equalizer')) {
        for (int i = 0; i < EqualizerPreset.bandFrequenciesHz.length; i++) {
          final gain = bands[i];
          if (gain.abs() >= 0.1) {
            final freq = EqualizerPreset.bandFrequenciesHz[i];
            filters.add('equalizer=f=$freq:t=o:w=1.0:g=${gain.toStringAsFixed(1)}');
          }
        }
      } else {
        warnings.add('Equalizer filter unavailable in this FFmpeg build.');
      }
    }

    // 4. Bass & Treble
    if (proc.bassGainDb.abs() >= 0.1) {
      if (hasFilter('bass')) {
        filters.add('bass=g=${proc.bassGainDb.toStringAsFixed(1)}:f=100');
      } else if (hasFilter('equalizer')) {
        filters.add('equalizer=f=100:t=o:w=1.2:g=${proc.bassGainDb.toStringAsFixed(1)}');
      }
    }
    if (proc.trebleGainDb.abs() >= 0.1) {
      if (hasFilter('treble')) {
        filters.add('treble=g=${proc.trebleGainDb.toStringAsFixed(1)}:f=3000');
      } else if (hasFilter('equalizer')) {
        filters.add('equalizer=f=6000:t=o:w=1.2:g=${proc.trebleGainDb.toStringAsFixed(1)}');
      }
    }

    // 5. Volume gain
    if (job.volumeGainDb.abs() >= 0.05 && hasFilter('volume')) {
      filters.add('volume=${job.volumeGainDb.toStringAsFixed(1)}dB');
    }

    // 6. EBU R128 Loudness Normalization
    if (job.normalizeLoudness) {
      if (hasFilter('loudnorm')) {
        filters.add('loudnorm=I=-16:TP=-1.5:LRA=11');
      } else {
        warnings.add('loudnorm filter unavailable in this FFmpeg build.');
      }
    }

    // 7. Silence trimming
    if (job.trimSilence &&
        job.silenceTrimMode != SilenceTrimMode.none &&
        hasFilter('silenceremove')) {
      final thresh = job.silenceThresholdDb.toStringAsFixed(1);
      final dur = job.silenceMinDurationSec.toStringAsFixed(2);
      switch (job.silenceTrimMode) {
        case SilenceTrimMode.leadingOnly:
          filters.add(
            'silenceremove=start_periods=1:start_duration=$dur:start_threshold=${thresh}dB',
          );
          break;
        case SilenceTrimMode.trailingOnly:
          filters.add(
            'silenceremove=stop_periods=1:stop_duration=$dur:stop_threshold=${thresh}dB',
          );
          break;
        case SilenceTrimMode.leadingAndTrailing:
          filters.add(
            'silenceremove=start_periods=1:start_duration=$dur:start_threshold=${thresh}dB:stop_periods=1:stop_duration=$dur:stop_threshold=${thresh}dB',
          );
          break;
        case SilenceTrimMode.none:
          break;
      }
    }

    // 8. Fade-in & Fade-out (computed against trimmed segment timeline!)
    if (job.fadeInSec > 0 && hasFilter('afade')) {
      filters.add('afade=t=in:ss=0:d=${job.fadeInSec.toStringAsFixed(2)}');
    }

    if (job.fadeOutSec > 0 && hasFilter('afade')) {
      final segmentMs = job.trimEndMs > job.trimStartMs
          ? (job.trimEndMs - job.trimStartMs)
          : (job.sourceDurationMs > job.trimStartMs
              ? (job.sourceDurationMs - job.trimStartMs)
              : 0);
      if (segmentMs > 200) {
        final segmentSec = segmentMs / 1000.0;
        final fadeDur = job.fadeOutSec.clamp(0.1, segmentSec);
        final fadeStart = (segmentSec - fadeDur).clamp(0.0, segmentSec);
        filters.add(
          'afade=t=out:st=${fadeStart.toStringAsFixed(2)}:d=${fadeDur.toStringAsFixed(2)}',
        );
      }
    }

    return filters;
  }
}
