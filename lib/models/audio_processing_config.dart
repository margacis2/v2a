import 'dart:convert';

enum ChannelMappingMode {
  none('Standard Layout', 'Uses selected channel count without custom pan mapping'),
  stereoMix('Stereo Downmix', 'ITU-R BS.775 clean stereo fold-down from surround'),
  monoFold('Mono Sum', 'Equal-power mono fold-down of all channels'),
  leftChannelOnly('Left Channel Only', 'Extract left channel to mono output'),
  rightChannelOnly('Right Channel Only', 'Extract right channel to mono output'),
  swapChannels('Swap Left / Right', 'Swap stereo left and right channels');

  final String label;
  final String description;
  const ChannelMappingMode(this.label, this.description);
}

class EqualizerPreset {
  final String name;
  final List<double> gainsDb;

  const EqualizerPreset(this.name, this.gainsDb);

  static const List<int> bandFrequenciesHz = [
    31,
    62,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  static const List<String> bandLabels = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1K',
    '2K',
    '4K',
    '8K',
    '16K',
  ];

  static const List<EqualizerPreset> presets = [
    EqualizerPreset('Flat', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    EqualizerPreset('Bass Boost', [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
    EqualizerPreset('Vocal Clarity', [-2, -2, -1, 1, 3, 4, 4, 3, 1, 0]),
    EqualizerPreset('Treble Sparkle', [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
    EqualizerPreset('Podcast / Speech', [-4, -3, -1, 2, 3, 4, 3, 2, 0, -2]),
    EqualizerPreset('Warm Studio', [3, 2, 2, 1, 0, 0, 1, 2, 2, 1]),
  ];
}

class AudioProcessingConfig {
  final bool equalizerEnabled;
  final List<double> eqBandsDb; // 10 bands: -12.0 to +12.0 dB
  final double bassGainDb; // -12.0 to +12.0 dB
  final double trebleGainDb; // -12.0 to +12.0 dB
  final bool noiseReductionEnabled;
  final double noiseReductionStrength; // 0.0 to 1.0
  final ChannelMappingMode channelMapping;

  const AudioProcessingConfig({
    this.equalizerEnabled = false,
    this.eqBandsDb = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.bassGainDb = 0.0,
    this.trebleGainDb = 0.0,
    this.noiseReductionEnabled = false,
    this.noiseReductionStrength = 0.5,
    this.channelMapping = ChannelMappingMode.none,
  });

  bool get hasActiveEqualizer =>
      equalizerEnabled && eqBandsDb.any((g) => g.abs() >= 0.1);

  bool get hasActiveToneControls =>
      bassGainDb.abs() >= 0.1 || trebleGainDb.abs() >= 0.1;

  bool get hasAnyProcessing =>
      hasActiveEqualizer ||
      hasActiveToneControls ||
      noiseReductionEnabled ||
      channelMapping != ChannelMappingMode.none;

  List<double> get normalizedBands {
    if (eqBandsDb.length == 10) return eqBandsDb;
    return List<double>.generate(
      10,
      (i) => i < eqBandsDb.length ? eqBandsDb[i].clamp(-12.0, 12.0) : 0.0,
    );
  }

  AudioProcessingConfig copyWith({
    bool? equalizerEnabled,
    List<double>? eqBandsDb,
    double? bassGainDb,
    double? trebleGainDb,
    bool? noiseReductionEnabled,
    double? noiseReductionStrength,
    ChannelMappingMode? channelMapping,
  }) {
    return AudioProcessingConfig(
      equalizerEnabled: equalizerEnabled ?? this.equalizerEnabled,
      eqBandsDb: eqBandsDb ?? List<double>.from(this.eqBandsDb),
      bassGainDb: bassGainDb ?? this.bassGainDb,
      trebleGainDb: trebleGainDb ?? this.trebleGainDb,
      noiseReductionEnabled:
          noiseReductionEnabled ?? this.noiseReductionEnabled,
      noiseReductionStrength:
          noiseReductionStrength ?? this.noiseReductionStrength,
      channelMapping: channelMapping ?? this.channelMapping,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'equalizerEnabled': equalizerEnabled,
      'eqBandsDb': normalizedBands,
      'bassGainDb': bassGainDb,
      'trebleGainDb': trebleGainDb,
      'noiseReductionEnabled': noiseReductionEnabled,
      'noiseReductionStrength': noiseReductionStrength,
      'channelMapping': channelMapping.name,
    };
  }

  String toJsonString() => jsonEncode(toMap());

  factory AudioProcessingConfig.fromMap(Map<String, dynamic> map) {
    final rawBands = map['eqBandsDb'];
    final List<double> parsedBands = [];
    if (rawBands is List) {
      for (final item in rawBands) {
        parsedBands.add(((item as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0));
      }
    }
    while (parsedBands.length < 10) {
      parsedBands.add(0.0);
    }

    return AudioProcessingConfig(
      equalizerEnabled: map['equalizerEnabled'] == true,
      eqBandsDb: parsedBands.take(10).toList(),
      bassGainDb: ((map['bassGainDb'] as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0),
      trebleGainDb: ((map['trebleGainDb'] as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0),
      noiseReductionEnabled: map['noiseReductionEnabled'] == true,
      noiseReductionStrength:
          ((map['noiseReductionStrength'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      channelMapping: ChannelMappingMode.values.firstWhere(
        (m) => m.name == map['channelMapping'],
        orElse: () => ChannelMappingMode.none,
      ),
    );
  }

  factory AudioProcessingConfig.fromJsonString(String? jsonStr) {
    if (jsonStr == null || jsonStr.trim().isEmpty) {
      return const AudioProcessingConfig();
    }
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        return AudioProcessingConfig.fromMap(decoded);
      }
    } catch (_) {}
    return const AudioProcessingConfig();
  }
}
