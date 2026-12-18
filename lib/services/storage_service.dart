import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DeviceStorageInfo {
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;
  final bool isVerified;

  const DeviceStorageInfo({
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
    this.isVerified = true,
  });

  double get usedPercentage {
    if (totalBytes <= 0) return 0.0;
    return (usedBytes / totalBytes) * 100.0;
  }

  String get totalFormatted =>
      isVerified && totalBytes > 0 ? StorageService.formatBytes(totalBytes) : 'Unavailable';
  String get usedFormatted =>
      isVerified && totalBytes > 0 ? StorageService.formatBytes(usedBytes) : 'Unavailable';
  String get availableFormatted =>
      isVerified && availableBytes >= 0 ? StorageService.formatBytes(availableBytes) : 'Unavailable';
}

class FolderStorageInfo {
  final String path;
  final int totalSizeBytes;
  final int fileCount;

  const FolderStorageInfo({
    required this.path,
    required this.totalSizeBytes,
    required this.fileCount,
  });

  String get sizeFormatted => StorageService.formatBytes(totalSizeBytes);
}

class StorageService {
  static const MethodChannel _channel = MethodChannel('com.v2a.converter/storage');

  static final StorageService _instance = StorageService._internal();
  factory StorageService() => _instance;
  StorageService._internal();

  /// Query genuine OS storage statistics (Android StatFs or Desktop volume query).
  /// Never returns fabricated fallback storage numbers.
  Future<DeviceStorageInfo> getDeviceStorageInfo({String? customPath}) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'getStorageStats',
          {'path': customPath},
        );

        if (result != null) {
          final total = (result['totalBytes'] as num?)?.toInt() ?? 0;
          final available = (result['availableBytes'] as num?)?.toInt() ?? 0;
          final used = (result['usedBytes'] as num?)?.toInt() ?? (total - available).clamp(0, total);

          return DeviceStorageInfo(
            totalBytes: total,
            usedBytes: used,
            availableBytes: available,
            isVerified: total > 0,
          );
        }
      } catch (e) {
        debugPrint('[StorageService] Android StatFs error: $e');
      }
      return const DeviceStorageInfo(
        totalBytes: 0,
        usedBytes: 0,
        availableBytes: 0,
        isVerified: false,
      );
    }

    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return _queryDesktopStorage(customPath);
    }

    return const DeviceStorageInfo(
      totalBytes: 0,
      usedBytes: 0,
      availableBytes: 0,
      isVerified: false,
    );
  }

  Future<DeviceStorageInfo> _queryDesktopStorage(String? targetPath) async {
    try {
      final pathToCheck = (targetPath != null && targetPath.isNotEmpty)
          ? targetPath
          : Directory.current.path;

      if (Platform.isWindows) {
        final driveMatch = RegExp(r'^([A-Za-z]):').firstMatch(pathToCheck);
        final driveLetter = (driveMatch?.group(1) ?? 'C').toUpperCase();
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          'Get-PSDrive -Name $driveLetter | Select-Object Used,Free | ConvertTo-Json -Compress',
        ]);
        if (res.exitCode == 0) {
          final out = res.stdout.toString().trim();
          final usedMatch = RegExp(r'"Used"\s*:\s*(\d+)').firstMatch(out);
          final freeMatch = RegExp(r'"Free"\s*:\s*(\d+)').firstMatch(out);
          final used = int.tryParse(usedMatch?.group(1) ?? '') ?? 0;
          final free = int.tryParse(freeMatch?.group(1) ?? '') ?? 0;
          final total = used + free;
          if (total > 0) {
            return DeviceStorageInfo(
              totalBytes: total,
              usedBytes: used,
              availableBytes: free,
              isVerified: true,
            );
          }
        }
      } else {
        final res = await Process.run('df', ['-k', pathToCheck]);
        if (res.exitCode == 0) {
          final lines = res.stdout.toString().trim().split('\n');
          if (lines.length >= 2) {
            final cols = lines.last.trim().split(RegExp(r'\s+'));
            if (cols.length >= 4) {
              final totalKb = int.tryParse(cols[1]) ?? 0;
              final usedKb = int.tryParse(cols[2]) ?? 0;
              final availKb = int.tryParse(cols[3]) ?? 0;
              if (totalKb > 0) {
                return DeviceStorageInfo(
                  totalBytes: totalKb * 1024,
                  usedBytes: usedKb * 1024,
                  availableBytes: availKb * 1024,
                  isVerified: true,
                );
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[StorageService] Desktop disk query warning: $e');
    }

    return const DeviceStorageInfo(
      totalBytes: 0,
      usedBytes: 0,
      availableBytes: 0,
      isVerified: false,
    );
  }

  /// Query real thermal status on Android (API 29+); falls back safely.
  Future<String> getThermalStatus() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final status = await _channel.invokeMethod<String>('getThermalStatus');
        if (status != null && status.isNotEmpty) return status;
      } catch (_) {}
    }
    return 'Optimal';
  }

  /// Calculates actual storage occupied by files inside the target directory
  Future<FolderStorageInfo> getFolderStorageInfo(String directoryPath) async {
    if (directoryPath.isEmpty) {
      return const FolderStorageInfo(path: '', totalSizeBytes: 0, fileCount: 0);
    }

    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        return FolderStorageInfo(path: directoryPath, totalSizeBytes: 0, fileCount: 0);
      }

      int totalSize = 0;
      int count = 0;

      final entities = dir.listSync(recursive: false, followLinks: false);
      for (final entity in entities) {
        if (entity is File) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.tmp_') && !name.startsWith('.v2a_tmp_')) {
            totalSize += await entity.length();
            count++;
          }
        }
      }

      return FolderStorageInfo(
        path: directoryPath,
        totalSizeBytes: totalSize,
        fileCount: count,
      );
    } catch (e) {
      debugPrint('[StorageService] Error calculating folder size: $e');
      return FolderStorageInfo(path: directoryPath, totalSizeBytes: 0, fileCount: 0);
    }
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    double size = bytes.toDouble();

    while (size >= 1024 && i < suffixes.length - 1) {
      size /= 1024;
      i++;
    }

    if (i <= 1) {
      return '${size.toStringAsFixed(0)} ${suffixes[i]}';
    }
    return '${size.toStringAsFixed(1)} ${suffixes[i]}';
  }
}
