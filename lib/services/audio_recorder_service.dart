import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import 'conversion_engine.dart';
import 'media_repository.dart';
import 'output_manager.dart';

class MicrophoneInfo {
  final List<String> inputs;
  final List<int> sampleRates;
  final bool hasMic;

  const MicrophoneInfo({
    this.inputs = const [],
    this.sampleRates = const [],
    this.hasMic = false,
  });
}

enum RecorderStatus { idle, recording, paused, finalizing }

class AudioRecorderService extends ChangeNotifier {
  static const MethodChannel _channel =
      MethodChannel('com.v2a.converter/recorder');

  static final AudioRecorderService _instance = AudioRecorderService._internal();
  factory AudioRecorderService() => _instance;
  AudioRecorderService._internal();

  RecorderStatus _status = RecorderStatus.idle;
  RecorderStatus get status => _status;

  Duration _elapsed = Duration.zero;
  Duration get elapsed => _elapsed;

  double _level = 0.0;
  double get level => _level;

  String? _currentTempPath;
  AudioFormat _targetFormat = AudioFormat.m4a;
  Timer? _ticker;

  bool get isSupported => !kIsWeb && Platform.isAndroid;

  Future<bool> hasMicPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('hasMicPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestMicPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestMicPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<MicrophoneInfo> getMicInfo() async {
    if (!isSupported) return const MicrophoneInfo();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getMicInfo');
      if (raw == null) return const MicrophoneInfo();
      return MicrophoneInfo(
        inputs: (raw['inputs'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
        sampleRates:
            (raw['sampleRates'] as List?)?.map((e) => (e as num).toInt()).toList() ??
                const [],
        hasMic: raw['hasMic'] as bool? ?? true,
      );
    } catch (_) {
      return const MicrophoneInfo();
    }
  }

  Future<void> startRecording({
    AudioFormat format = AudioFormat.m4a,
    int sampleRate = 48000,
    int bitrateBps = 192000,
    bool stereo = false,
    bool noiseSuppression = true,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('Audio recording is supported on Android devices.');
    }
    final granted = await hasMicPermission() || await requestMicPermission();
    if (!granted) {
      throw StateError('Microphone permission was denied.');
    }

    final outDir = await OutputManager().getActiveOutputDirectory();
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    _targetFormat = format;
    _currentTempPath = p.join(
      outDir.path,
      format == AudioFormat.m4a ? 'V2A_Rec_$stamp.m4a' : '.v2a_rec_$stamp.m4a',
    );

    await _channel.invokeMethod('startRecording', {
      'outputPath': _currentTempPath,
      'sampleRate': sampleRate,
      'bitrateBps': bitrateBps,
      'channels': stereo ? 2 : 1,
      'noiseSuppression': noiseSuppression,
    });

    _elapsed = Duration.zero;
    _level = 0.0;
    _status = RecorderStatus.recording;
    _startTicker();
    notifyListeners();
  }

  Future<void> pause() async {
    if (_status != RecorderStatus.recording) return;
    await _channel.invokeMethod('pauseRecording');
    _status = RecorderStatus.paused;
    _level = 0.0;
    notifyListeners();
  }

  Future<void> resume() async {
    if (_status != RecorderStatus.paused) return;
    await _channel.invokeMethod('resumeRecording');
    _status = RecorderStatus.recording;
    notifyListeners();
  }

  Future<MediaAsset?> stopAndSave() async {
    if (_status != RecorderStatus.recording && _status != RecorderStatus.paused) {
      return null;
    }
    _ticker?.cancel();
    _ticker = null;
    _status = RecorderStatus.finalizing;
    _level = 0.0;
    notifyListeners();

    try {
      final recordedPath = await _channel.invokeMethod<String>('stopRecording');
      if (recordedPath == null || !await File(recordedPath).exists()) {
        _status = RecorderStatus.idle;
        notifyListeners();
        return null;
      }

      String finalPath = recordedPath;
      if (_targetFormat != AudioFormat.m4a) {
        final outDir = await OutputManager().getActiveOutputDirectory();
        final baseName = p.basenameWithoutExtension(recordedPath).replaceFirst(
              RegExp(r'^\.v2a_rec_'),
              'V2A_Rec_',
            );
        final recSize = await File(recordedPath).length();
        final job = ConversionJob(
          id: 'rec_${DateTime.now().microsecondsSinceEpoch}',
          sourcePath: recordedPath,
          sourceFileName: p.basename(recordedPath),
          sourceSizeBytes: recSize,
          sourceDurationMs: _elapsed.inMilliseconds,
          outputDirectory: outDir.path,
          requestedFileName: '$baseName.${_targetFormat.extension}',
          format: _targetFormat,
          mode: ConversionMode.reEncode,
          bitrateKbps: _targetFormat == AudioFormat.flac || _targetFormat == AudioFormat.wav
              ? 0
              : 192,
          sampleRateHz: 48000,
          createdAt: DateTime.now(),
        );
        final res = await ConversionEngine().executeConversion(
          job: job,
          onProgress: ({
            required double progress,
            required double speedRatio,
            required int currentTimeMs,
            required int elapsedSeconds,
            required int estimatedRemainingSeconds,
          }) {},
        );
        if (res.success && res.outputPath.isNotEmpty) {
          finalPath = res.outputPath;
          try {
            await File(recordedPath).delete();
          } catch (_) {}
        }
      }

      final asset = await MediaRepository().registerGeneratedOutput(finalPath);
      _status = RecorderStatus.idle;
      notifyListeners();
      return asset;
    } catch (e) {
      _status = RecorderStatus.idle;
      notifyListeners();
      rethrow;
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) async {
      if (_status == RecorderStatus.recording) {
        _elapsed += const Duration(milliseconds: 200);
        try {
          final amp = await _channel.invokeMethod<int>('getAmplitude') ?? 0;
          _level = (amp / 32767.0).clamp(0.0, 1.0);
        } catch (_) {}
        notifyListeners();
      }
    });
  }
}
