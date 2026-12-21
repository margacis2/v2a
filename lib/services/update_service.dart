import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UpdateAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;

  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });
}

class UpdateCheckResult {
  final bool hasUpdate;
  final String currentVersion;
  final String? latestVersion;
  final String? releaseName;
  final String? releaseNotes;
  final String? releaseUrl;
  final String? publishedAt;
  final UpdateAsset? compatibleApk;
  final String? error;

  const UpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    this.latestVersion,
    this.releaseName,
    this.releaseNotes,
    this.releaseUrl,
    this.publishedAt,
    this.compatibleApk,
    this.error,
  });
}

class UpdateService {
  static const String currentVersion = '1.2.4';
  static const String githubProfileUrl = 'https://github.com/margacis2';
  static const String githubRepoUrl = 'https://github.com/margacis2/v2a';
  static const String _latestReleaseApi =
      'https://api.github.com/repos/margacis2/v2a/releases/latest';
  static const String _autoCheckKey = 'v2a_auto_update_check';
  static const String _lastCheckKey = 'v2a_last_update_check_ms';
  static const MethodChannel _appChannel =
      MethodChannel('com.v2a.converter/app');

  static Future<bool> isAutoUpdateEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoCheckKey) ?? true;
  }

  static Future<void> setAutoUpdateEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoCheckKey, enabled);
  }

  static Future<bool> shouldAutoCheckNow() async {
    final enabled = await isAutoUpdateEnabled();
    if (!enabled) return false;
    final prefs = await SharedPreferences.getInstance();
    final lastMs = prefs.getInt(_lastCheckKey) ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    // Check at most once every 12 hours automatically
    return (nowMs - lastMs) >= const Duration(hours: 12).inMilliseconds;
  }

  static Future<bool> openUrl(String url) async {
    try {
      if (Platform.isAndroid) {
        final result =
            await _appChannel.invokeMethod<bool>('openUrl', {'url': url});
        return result ?? false;
      } else if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', url]);
        return true;
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
        return true;
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<List<String>> _getDeviceAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final abis = await _appChannel.invokeMethod<List<dynamic>>('getDeviceAbis');
      if (abis != null) {
        return abis.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const ['arm64-v8a'];
  }

  static bool isNewerVersion(String latestRaw, String currentRaw) {
    final latest = _parseSemver(latestRaw);
    final current = _parseSemver(currentRaw);
    for (var i = 0; i < 3; i++) {
      if (latest[i] != current[i]) {
        return latest[i] > current[i];
      }
    }
    return false;
  }

  static List<int> _parseSemver(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('-').first.split('+').first;
    final parts = clean.split('.');
    return [
      parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0,
      parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
      parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0,
    ];
  }

  static Future<UpdateCheckResult> checkForUpdates({bool markChecked = true}) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      final req = await client.getUrl(Uri.parse(_latestReleaseApi));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'V2A/$currentVersion');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();

      if (res.statusCode == 403) {
        return const UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          error: 'GitHub API rate limit reached. Please try again later.',
        );
      }
      if (res.statusCode != 200) {
        return UpdateCheckResult(
          hasUpdate: false,
          currentVersion: currentVersion,
          error: 'Could not check for updates (HTTP ${res.statusCode}).',
        );
      }

      if (markChecked) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
      }

      final data = jsonDecode(body) as Map<String, dynamic>;
      final tagName = (data['tag_name'] as String?) ?? '';
      final latestVersion = tagName.replaceFirst(RegExp(r'^[vV]'), '');
      final releaseName = (data['name'] as String?) ?? tagName;
      final releaseNotes = (data['body'] as String?) ?? '';
      final releaseUrl = (data['html_url'] as String?) ?? githubRepoUrl;
      final publishedAt = (data['published_at'] as String?);

      final rawAssets = (data['assets'] as List<dynamic>?) ?? const [];
      final apkAssets = <UpdateAsset>[];
      for (final a in rawAssets) {
        if (a is Map<String, dynamic>) {
          final name = (a['name'] as String?) ?? '';
          final url = (a['browser_download_url'] as String?) ?? '';
          final size = (a['size'] as int?) ?? 0;
          if (name.toLowerCase().endsWith('.apk') && url.startsWith('https://')) {
            apkAssets.add(UpdateAsset(name: name, downloadUrl: url, sizeBytes: size));
          }
        }
      }

      final deviceAbis = await _getDeviceAbis();
      UpdateAsset? compatible;
      for (final abi in deviceAbis) {
        for (final apk in apkAssets) {
          if (apk.name.toLowerCase().contains(abi.toLowerCase())) {
            compatible = apk;
            break;
          }
        }
        if (compatible != null) break;
      }
      compatible ??= apkAssets.where((a) => a.name.toLowerCase().contains('universal')).firstOrNull;
      compatible ??= apkAssets.firstOrNull;

      final hasUpdate = latestVersion.isNotEmpty && isNewerVersion(latestVersion, currentVersion);

      return UpdateCheckResult(
        hasUpdate: hasUpdate,
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        releaseName: releaseName,
        releaseNotes: releaseNotes,
        releaseUrl: releaseUrl,
        publishedAt: publishedAt,
        compatibleApk: compatible,
      );
    } on SocketException {
      return const UpdateCheckResult(
        hasUpdate: false,
        currentVersion: currentVersion,
        error: 'No internet connection. Please check your network and try again.',
      );
    } catch (e) {
      return UpdateCheckResult(
        hasUpdate: false,
        currentVersion: currentVersion,
        error: 'Update check failed: $e',
      );
    } finally {
      client?.close(force: true);
    }
  }

  static Future<String> downloadApk(
    UpdateAsset asset, {
    void Function(double progress, int received, int total)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final outFile = File(p.join(dir.path, asset.name));
    if (await outFile.exists()) {
      await outFile.delete();
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(asset.downloadUrl));
      req.headers.set('User-Agent', 'V2A/$currentVersion');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('Download failed with HTTP ${res.statusCode}');
      }

      final total = res.contentLength > 0 ? res.contentLength : asset.sizeBytes;
      var received = 0;
      final sink = outFile.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (onProgress != null && total > 0) {
          onProgress((received / total).clamp(0.0, 1.0), received, total);
        }
      }
      await sink.flush();
      await sink.close();
      return outFile.path;
    } finally {
      client.close(force: true);
    }
  }

  static Future<OpenResult> installApk(String filePath) async {
    return OpenFilex.open(filePath);
  }
}
