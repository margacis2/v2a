import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AiModelStatus {
  builtInReady,
  notInstalled,
  downloading,
  paused,
  installed,
  error,
}

class AiModelDescriptor {
  final String id;
  final String name;
  final String version;
  final String license;
  final String sourceRepo;
  final int approxBytes;
  final String? downloadUrl;
  final String? expectedSha256;
  final String fileName;
  final String compatibilityNote;
  final bool isBuiltIn;
  final bool supportsNativeInference;

  const AiModelDescriptor({
    required this.id,
    required this.name,
    required this.version,
    required this.license,
    required this.sourceRepo,
    required this.approxBytes,
    this.downloadUrl,
    this.expectedSha256,
    required this.fileName,
    required this.compatibilityNote,
    this.isBuiltIn = false,
    this.supportsNativeInference = true,
  });

  String get formattedSize {
    if (approxBytes <= 0) return 'Built-in (<0.3 MB)';
    if (approxBytes < 1024 * 1024) {
      return '${(approxBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(approxBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class AiModelRuntimeState {
  final AiModelStatus status;
  final double progress;
  final int downloadedBytes;
  final String? localPath;
  final String? actualSha256;
  final String? errorMessage;

  const AiModelRuntimeState({
    required this.status,
    this.progress = 0.0,
    this.downloadedBytes = 0,
    this.localPath,
    this.actualSha256,
    this.errorMessage,
  });
}

class AiModelManager extends ChangeNotifier {
  static final AiModelManager _instance = AiModelManager._internal();
  factory AiModelManager() => _instance;
  AiModelManager._internal();

  static const String _prefsKey = 'v2a_ai_models_state_v1';

  static const List<AiModelDescriptor> catalog = [
    AiModelDescriptor(
      id: 'v2a_native_dsp',
      name: 'V2A Native C/C++ Speech DSP',
      version: '2.0.2',
      license: 'MIT / BSD-3-Clause',
      sourceRepo: 'local:native/v2a_dsp',
      approxBytes: 0,
      fileName: 'libv2a_dsp.so',
      compatibilityNote:
          'CPU / ARM NEON native biquad + dynamics + FFmpeg afftdn spectral denoiser. Always available offline.',
      isBuiltIn: true,
      supportsNativeInference: true,
    ),
    AiModelDescriptor(
      id: 'rnnoise_xiph',
      name: 'RNNoise Speech Denoiser',
      version: '0.2.0',
      license: 'BSD-3-Clause',
      sourceRepo: 'https://github.com/xiph/rnnoise',
      approxBytes: 18500000,
      downloadUrl:
          'https://media.xiph.org/rnnoise/models/rnnoise_data-0a8755f8e2d834eff6a54714ecc7d75f9932e845df35f8b59bc52a7cfe6e8b37.tar.gz',
      expectedSha256:
          '0a8755f8e2d834eff6a54714ecc7d75f9932e845df35f8b59bc52a7cfe6e8b37',
      fileName: 'rnnoise_weights.tar.gz',
      compatibilityNote:
          'Targets speech noise suppression (48 kHz). Does not separate music or overlapping speakers.',
      supportsNativeInference: true,
    ),
    AiModelDescriptor(
      id: 'deepfilternet3',
      name: 'DeepFilterNet3 (ONNX)',
      version: '0.5.6',
      license: 'MIT / Apache-2.0',
      sourceRepo: 'https://github.com/Rikorose/DeepFilterNet',
      approxBytes: 9200000,
      downloadUrl:
          'https://github.com/Rikorose/DeepFilterNet/raw/main/models/DeepFilterNet3_onnx.tar.gz',
      fileName: 'DeepFilterNet3_onnx.tar.gz',
      compatibilityNote:
          'High-quality speech enhancement archive. Requires ONNX Runtime EP; base APK uses C++/FFmpeg speech pipeline unless ORT is enabled.',
      supportsNativeInference: false,
    ),
    AiModelDescriptor(
      id: 'gtcrn_light',
      name: 'GTCRN Ultra-Light Speech (ONNX)',
      version: '1.0.0',
      license: 'MIT',
      sourceRepo: 'https://github.com/Xiaobin-Rong/gtcrn',
      approxBytes: 1400000,
      downloadUrl:
          'https://github.com/Xiaobin-Rong/gtcrn/raw/main/stream/onnx_models/gtcrn_simple.onnx',
      fileName: 'gtcrn_simple.onnx',
      compatibilityNote:
          'Ultra-light speech model (~48 KB params). Requires ONNX Runtime EP; CPU fallback routes through V2A Speech DSP.',
      supportsNativeInference: false,
    ),
  ];

  final Map<String, AiModelRuntimeState> _states = {};
  final Map<String, http.Client> _activeClients = {};
  final Set<String> _pausedIds = {};
  bool _initialized = false;

  String get hardwareAccelerationSummary =>
      'Active backend: CPU (${Platform.numberOfProcessors} cores, ARM64/NDK C++ DSP). '
      'NNAPI / ONNX Runtime GPU EP is not bundled in base APK to keep APK lightweight.';

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    for (final m in catalog) {
      _states[m.id] = AiModelRuntimeState(
        status:
            m.isBuiltIn ? AiModelStatus.builtInReady : AiModelStatus.notInstalled,
      );
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final m = entry.value as Map<String, dynamic>;
          final path = m['localPath'] as String?;
          if (path != null && await File(path).exists()) {
            final len = await File(path).length();
            _states[entry.key] = AiModelRuntimeState(
              status: AiModelStatus.installed,
              progress: 1.0,
              downloadedBytes: len,
              localPath: path,
              actualSha256: m['sha256'] as String?,
            );
          }
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  AiModelRuntimeState stateFor(String modelId) {
    return _states[modelId] ??
        const AiModelRuntimeState(status: AiModelStatus.notInstalled);
  }

  Future<Directory> _modelsDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'ai_models'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<int> totalStorageUsedBytes() async {
    int sum = 0;
    for (final st in _states.values) {
      if (st.localPath != null && await File(st.localPath!).exists()) {
        sum += await File(st.localPath!).length();
      }
    }
    return sum;
  }

  Future<void> _persistStates() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{};
      for (final entry in _states.entries) {
        if (entry.value.status == AiModelStatus.installed &&
            entry.value.localPath != null) {
          map[entry.key] = {
            'localPath': entry.value.localPath,
            'sha256': entry.value.actualSha256,
          };
        }
      }
      await prefs.setString(_prefsKey, jsonEncode(map));
    } catch (_) {}
  }

  Future<void> downloadModel(String modelId) async {
    final desc = catalog.where((m) => m.id == modelId).firstOrNull;
    if (desc == null || desc.isBuiltIn || desc.downloadUrl == null) return;

    _pausedIds.remove(modelId);
    final dir = await _modelsDir();
    final partFile = File(p.join(dir.path, '${desc.fileName}.part'));
    final finalFile = File(p.join(dir.path, desc.fileName));

    int existingBytes = await partFile.exists() ? await partFile.length() : 0;
    final client = http.Client();
    _activeClients[modelId] = client;

    _states[modelId] = AiModelRuntimeState(
      status: AiModelStatus.downloading,
      downloadedBytes: existingBytes,
      progress: desc.approxBytes > 0
          ? (existingBytes / desc.approxBytes).clamp(0.0, 0.99)
          : 0.0,
    );
    notifyListeners();

    IOSink? sink;
    try {
      final req = http.Request('GET', Uri.parse(desc.downloadUrl!));
      if (existingBytes > 0) {
        req.headers['Range'] = 'bytes=$existingBytes-';
      }
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        throw HttpException('HTTP ${resp.statusCode} while downloading ${desc.name}');
      }

      final append = resp.statusCode == 206 && existingBytes > 0;
      if (!append) existingBytes = 0;
      final total = (resp.contentLength != null && resp.contentLength! > 0)
          ? existingBytes + resp.contentLength!
          : desc.approxBytes;

      final activeSink = partFile.openWrite(mode: append ? FileMode.append : FileMode.write);
      sink = activeSink;
      int received = existingBytes;

      await for (final chunk in resp.stream) {
        if (_pausedIds.contains(modelId)) {
          await activeSink.flush();
          await activeSink.close();
          sink = null;
          _states[modelId] = AiModelRuntimeState(
            status: AiModelStatus.paused,
            downloadedBytes: received,
            progress: total > 0 ? (received / total).clamp(0.0, 0.99) : 0.0,
          );
          notifyListeners();
          return;
        }
        activeSink.add(chunk);
        received += chunk.length;
        _states[modelId] = AiModelRuntimeState(
          status: AiModelStatus.downloading,
          downloadedBytes: received,
          progress: total > 0 ? (received / total).clamp(0.0, 0.99) : 0.0,
        );
        notifyListeners();
      }

      await activeSink.flush();
      await activeSink.close();
      sink = null;

      // Verify SHA-256 checksum
      final digest = await sha256.bind(partFile.openRead()).first;
      final actualHex = digest.toString().toLowerCase();
      if (desc.expectedSha256 != null &&
          actualHex != desc.expectedSha256!.toLowerCase()) {
        await partFile.delete();
        _states[modelId] = AiModelRuntimeState(
          status: AiModelStatus.error,
          errorMessage: 'Checksum verification failed ($actualHex)',
        );
        notifyListeners();
        return;
      }

      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(finalFile.path);

      _states[modelId] = AiModelRuntimeState(
        status: AiModelStatus.installed,
        progress: 1.0,
        downloadedBytes: await finalFile.length(),
        localPath: finalFile.path,
        actualSha256: actualHex,
      );
      await _persistStates();
      notifyListeners();
    } catch (e) {
      await sink?.close();
      if (!_pausedIds.contains(modelId)) {
        _states[modelId] = AiModelRuntimeState(
          status: AiModelStatus.error,
          downloadedBytes: existingBytes,
          errorMessage: e.toString(),
        );
        notifyListeners();
      }
    } finally {
      _activeClients.remove(modelId)?.close();
    }
  }

  void pauseDownload(String modelId) {
    _pausedIds.add(modelId);
  }

  Future<void> cancelDownload(String modelId) async {
    _pausedIds.remove(modelId);
    _activeClients.remove(modelId)?.close();
    final desc = catalog.where((m) => m.id == modelId).firstOrNull;
    if (desc != null) {
      final dir = await _modelsDir();
      final partFile = File(p.join(dir.path, '${desc.fileName}.part'));
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
    }
    _states[modelId] = const AiModelRuntimeState(status: AiModelStatus.notInstalled);
    notifyListeners();
  }

  Future<void> deleteModel(String modelId) async {
    final desc = catalog.where((m) => m.id == modelId).firstOrNull;
    if (desc == null || desc.isBuiltIn) return;
    await cancelDownload(modelId);
    final dir = await _modelsDir();
    final f = File(p.join(dir.path, desc.fileName));
    if (await f.exists()) {
      try {
        await f.delete();
      } catch (_) {}
    }
    _states[modelId] = const AiModelRuntimeState(status: AiModelStatus.notInstalled);
    await _persistStates();
    notifyListeners();
  }
}
