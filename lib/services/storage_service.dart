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

class DeviceResourceSnapshot {
  final int totalRamBytes;
  final int availableRamBytes;
  final int appMemoryBytes;
  final bool lowMemory;
  final double? cpuUsagePercent;
  final String cpuArch;
  final int cpuCores;
  final int? batteryLevel;
  final double? batteryTempC;
  final String thermalStatus;
  final int totalStorageBytes;
  final int availableStorageBytes;
  final bool isVerified;

  const DeviceResourceSnapshot({
    required this.totalRamBytes,
    required this.availableRamBytes,
    required this.appMemoryBytes,
    this.lowMemory = false,
    this.cpuUsagePercent,
    this.cpuArch = 'unknown',
    this.cpuCores = 4,
    this.batteryLevel,
    this.batteryTempC,
    this.thermalStatus = 'Normal',
    this.totalStorageBytes = 0,
    required this.availableStorageBytes,
    this.isVerified = true,
  });

  int get usedRamBytes => (totalRamBytes - availableRamBytes).clamp(0, totalRamBytes);

  double get ramUsageFraction =>
      totalRamBytes > 0 ? (usedRamBytes / totalRamBytes).clamp(0.0, 1.0) : 0.0;

  String get ramSummary {
    if (totalRamBytes <= 0) return 'Unavailable';
    final usedGb = usedRamBytes / (1024 * 1024 * 1024);
    final totalGb = totalRamBytes / (1024 * 1024 * 1024);
    return '${usedGb.toStringAsFixed(1)} GB / ${totalGb.toStringAsFixed(0)} GB';
  }

  String get appMemoryFormatted => StorageService.formatBytes(appMemoryBytes);
  String get availableStorageFormatted => StorageService.formatBytes(availableStorageBytes);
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

  /// Queries real-time RAM, app memory, CPU, battery, thermal, and storage telemetry.
  /// Never fabricates unmeasurable CPU percentages.
  Future<DeviceResourceSnapshot> getDeviceResourceSnapshot({String? customPath}) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'getDeviceResourceMetrics',
          {'path': customPath},
        );
        if (raw != null) {
          return DeviceResourceSnapshot(
            totalRamBytes: (raw['totalRamBytes'] as num?)?.toInt() ?? 0,
            availableRamBytes: (raw['availableRamBytes'] as num?)?.toInt() ?? 0,
            appMemoryBytes: (raw['appMemoryBytes'] as num?)?.toInt() ?? 0,
            lowMemory: raw['lowMemory'] == true,
            cpuUsagePercent: (raw['cpuUsagePercent'] as num?)?.toDouble(),
            cpuArch: raw['cpuArch'] as String? ?? Platform.operatingSystem,
            cpuCores: (raw['cpuCores'] as num?)?.toInt() ?? Platform.numberOfProcessors,
            batteryLevel: (raw['batteryLevel'] as num?)?.toInt(),
            batteryTempC: (raw['batteryTempC'] as num?)?.toDouble(),
            thermalStatus: raw['thermalStatus'] as String? ?? 'Normal',
            totalStorageBytes: (raw['totalStorageBytes'] as num?)?.toInt() ?? 0,
            availableStorageBytes: (raw['availableStorageBytes'] as num?)?.toInt() ?? 0,
            isVerified: true,
          );
        }
      } catch (e) {
        debugPrint('[StorageService] getDeviceResourceMetrics error: $e');
      }
    }

    final storage = await getDeviceStorageInfo(customPath: customPath);
    final rss = ProcessInfo.currentRss;

    if (!kIsWeb && Platform.isWindows) {
      try {
        final proc = await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-Command',
            r'$os = Get-CimInstance Win32_OperatingSystem; "$($os.TotalVisibleMemorySize * 1024)|$($os.FreePhysicalMemory * 1024)"',
          ],
        );
        if (proc.exitCode == 0) {
          final parts = proc.stdout.toString().trim().split('|');
          if (parts.length == 2) {
            final total = int.tryParse(parts[0].trim()) ?? 0;
            final avail = int.tryParse(parts[1].trim()) ?? 0;
            return DeviceResourceSnapshot(
              totalRamBytes: total,
              availableRamBytes: avail,
              appMemoryBytes: rss,
              cpuArch: 'x86_64',
              cpuCores: Platform.numberOfProcessors,
              thermalStatus: 'Normal',
              totalStorageBytes: storage.totalBytes,
              availableStorageBytes: storage.availableBytes,
              isVerified: total > 0,
            );
          }
        }
      } catch (_) {}
    }

    return DeviceResourceSnapshot(
      totalRamBytes: 0,
      availableRamBytes: 0,
      appMemoryBytes: rss,
      cpuArch: Platform.operatingSystem,
      cpuCores: Platform.numberOfProcessors,
      thermalStatus: 'Normal',
      totalStorageBytes: storage.totalBytes,
      availableStorageBytes: storage.availableBytes,
      isVerified: storage.isVerified,
    );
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
