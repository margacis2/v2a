import 'package:flutter/material.dart';
import '../models/audio_processing_config.dart';

/// Shared studio panel for 10-band EQ, bass/treble, noise reduction,
/// silence trimming, fade effects, and channel mapping.
class AudioProcessingPanel extends StatelessWidget {
  final AudioProcessingConfig config;
  final ValueChanged<AudioProcessingConfig> onChanged;
  final double fadeInSec;
  final double fadeOutSec;
  final ValueChanged<double>? onFadeInChanged;
  final ValueChanged<double>? onFadeOutChanged;
  final bool removeSilence;
  final ValueChanged<bool>? onRemoveSilenceChanged;

  const AudioProcessingPanel({
    super.key,
    required this.config,
    required this.onChanged,
    this.fadeInSec = 0.0,
    this.fadeOutSec = 0.0,
    this.onFadeInChanged,
    this.onFadeOutChanged,
    this.removeSilence = false,
    this.onRemoveSilenceChanged,
  });

  bool _matchesPreset(EqualizerPreset preset) {
    final bands = config.normalizedBands;
    for (var i = 0; i < 10; i++) {
      if ((bands[i] - preset.gainsDb[i]).abs() > 0.15) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bands = config.normalizedBands;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Channel Routing
        Text(
          'Channel Routing',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: ChannelMappingMode.values.map((mode) {
            final selected = config.channelMapping == mode;
            return ChoiceChip(
              label: Text(mode.label, style: const TextStyle(fontSize: 12)),
              selected: selected,
              onSelected: (_) => onChanged(config.copyWith(channelMapping: mode)),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),

        // 10-Band Equalizer
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('10-Band Graphic Equalizer', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          subtitle: Text(
            config.equalizerEnabled ? '31 Hz to 16 kHz active' : 'Disabled (flat bypass)',
            style: const TextStyle(fontSize: 12),
          ),
          value: config.equalizerEnabled,
          onChanged: (v) => onChanged(config.copyWith(equalizerEnabled: v)),
        ),
        if (config.equalizerEnabled) ...[
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: EqualizerPreset.presets.map((preset) {
                final selected = _matchesPreset(preset);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(preset.name, style: const TextStyle(fontSize: 12)),
                    selected: selected,
                    onSelected: (_) => onChanged(
                      config.copyWith(
                        equalizerEnabled: preset.name != 'Flat',
                        eqBandsDb: List<double>.from(preset.gainsDb),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(10, (idx) {
                  final val = bands[idx];
                  return SizedBox(
                    width: 44,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${val >= 0 ? '+' : ''}${val.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: val.abs() > 0.2
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        SizedBox(
                          height: 128,
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Slider(
                              value: val.clamp(-12.0, 12.0),
                              min: -12.0,
                              max: 12.0,
                              divisions: 24,
                              onChanged: (newVal) {
                                final next = List<double>.from(bands);
                                next[idx] = newVal;
                                onChanged(
                                  config.copyWith(
                                    equalizerEnabled: true,
                                    eqBandsDb: next,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        Text(
                          EqualizerPreset.bandLabels[idx],
                          style: TextStyle(
                            fontSize: 10,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),

        // Bass & Treble Shelf (responsive on narrow screens so Slider never overflows)
        LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 380;
            final bassCard = _ToneSliderCard(
              label: 'Bass',
              valueDb: config.bassGainDb,
              onChanged: (v) => onChanged(config.copyWith(bassGainDb: v)),
            );
            final trebleCard = _ToneSliderCard(
              label: 'Treble',
              valueDb: config.trebleGainDb,
              onChanged: (v) => onChanged(config.copyWith(trebleGainDb: v)),
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  bassCard,
                  const SizedBox(height: 10),
                  trebleCard,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: bassCard),
                const SizedBox(width: 12),
                Expanded(child: trebleCard),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Noise Reduction
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Noise Reduction (FFmpeg FFT)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text(
            config.noiseReductionEnabled
                ? 'Strength ${(config.noiseReductionStrength * 100).round()}%'
                : 'Preserve raw noise profile without denoising filter',
            style: const TextStyle(fontSize: 12),
          ),
          value: config.noiseReductionEnabled,
          onChanged: (v) => onChanged(config.copyWith(noiseReductionEnabled: v)),
        ),
        if (config.noiseReductionEnabled)
          Slider(
            value: config.noiseReductionStrength.clamp(0.1, 1.0),
            min: 0.1,
            max: 1.0,
            divisions: 9,
            label: '${(config.noiseReductionStrength * 100).round()}%',
            onChanged: (v) => onChanged(config.copyWith(noiseReductionStrength: v)),
          ),

        if (onRemoveSilenceChanged != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Silence Detection & Trim', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: Text(
              removeSilence
                  ? 'Trims leading & trailing silence below -50 dB'
                  : 'Keep leading/trailing silence intact',
              style: const TextStyle(fontSize: 12),
            ),
            value: removeSilence,
            onChanged: onRemoveSilenceChanged,
          ),

        if (onFadeInChanged != null && onFadeOutChanged != null) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 380;
              final fadeInCol = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Fade-In: ${fadeInSec.toStringAsFixed(1)}s', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  Slider(
                    value: fadeInSec.clamp(0.0, 10.0),
                    min: 0.0,
                    max: 10.0,
                    divisions: 20,
                    onChanged: onFadeInChanged,
                  ),
                ],
              );
              final fadeOutCol = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Fade-Out: ${fadeOutSec.toStringAsFixed(1)}s', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  Slider(
                    value: fadeOutSec.clamp(0.0, 10.0),
                    min: 0.0,
                    max: 10.0,
                    divisions: 20,
                    onChanged: onFadeOutChanged,
                  ),
                ],
              );
              if (narrow) {
                return Column(children: [fadeInCol, fadeOutCol]);
              }
              return Row(
                children: [
                  Expanded(child: fadeInCol),
                  const SizedBox(width: 12),
                  Expanded(child: fadeOutCol),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _ToneSliderCard extends StatelessWidget {
  final String label;
  final double valueDb;
  final ValueChanged<double> onChanged;

  const _ToneSliderCard({
    required this.label,
    required this.valueDb,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              Text(
                '${valueDb >= 0 ? '+' : ''}${valueDb.toStringAsFixed(1)} dB',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: valueDb.clamp(-12.0, 12.0),
            min: -12.0,
            max: 12.0,
            divisions: 24,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
