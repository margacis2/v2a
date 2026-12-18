import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'storage_service.dart';

class StorageCheckResult {
  final bool isWritable;
  final bool hasEnoughSpace;
  final int availableBytes;
  final String? errorMessage;

  const StorageCheckResult({
    required this.isWritable,
    required this.hasEnoughSpace,
    required this.availableBytes,
    this.errorMessage,
  });

  bool get ok => isWritable && hasEnoughSpace;
}

class OutputManager {
  static const String keyCustomOutputDir = 'v2a_custom_output_dir';
  static const MethodChannel _androidChannel = MethodChannel('com.v2a.converter/storage');

  static final OutputManager _instance = OutputManager._internal();
  factory OutputManager() => _instance;
  OutputManager._internal();

  /// Gets the user's active output directory.
  Future<Directory> getActiveOutputDirectory() async {
    final prefs = await SharedPreferences.getInstance();
    final customPath = prefs.getString(keyCustomOutputDir);

    if (customPath != null && customPath.isNotEmpty) {
      final customDir = Directory(customPath);
      if (await _isWritable(customDir)) {
        return customDir;
      }
    }

    return await getDefaultOutputDirectory();
  }

  /// Sets a custom output directory chosen by the user
  Future<bool> setCustomOutputDirectory(String path) async {
    final dir = Directory(path);
    if (!await _isWritable(dir)) {
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyCustomOutputDir, path);
    return true;
  }

  /// Resets to default V2A folder
  Future<void> resetToDefaultOutputDirectory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyCustomOutputDir);
  }

  /// Returns the default output directory.
  /// On Android, prefers public Music/V2A or Download/V2A if writable; otherwise app external Music/V2A
  /// (and exports copies to public MediaStore Music/V2A when direct access is restricted by Scoped Storage).
  Future<Directory> getDefaultOutputDirectory() async {
    if (!kIsWeb && Platform.isAndroid) {
      final publicMusicV2A = Directory('/storage/emulated/0/Music/V2A');
      if (await _isWritable(publicMusicV2A)) {
        return publicMusicV2A;
      }

      final publicDownloadV2A = Directory('/storage/emulated/0/Download/V2A');
      if (await _isWritable(publicDownloadV2A)) {
        return publicDownloadV2A;
      }

      try {
        final extDirs = await getExternalStorageDirectories(type: StorageDirectory.music);
        if (extDirs != null && extDirs.isNotEmpty) {
          final fallbackDir = Directory(p.join(extDirs.first.path, 'V2A'));
          if (await _isWritable(fallbackDir)) {
            return fallbackDir;
          }
        }
        final extDir = await getExternalStorageDirectory();
        if (extDir != null) {
          final fallbackDir = Directory(p.join(extDir.path, 'V2A'));
          if (await _isWritable(fallbackDir)) {
            return fallbackDir;
          }
        }
      } catch (_) {}
    }

    final appDocDir = await getApplicationDocumentsDirectory();
    final v2aFolder = Directory(p.join(appDocDir.path, 'V2A'));
    if (!await v2aFolder.exists()) {
      await v2aFolder.create(recursive: true);
    }
    return v2aFolder;
  }

  /// Proposes a collision-free unique filename based on the requested name and target directory.
  Future<String> resolveUniqueFileName({
    required String directoryPath,
    required String baseName,
    required String extension,
  }) async {
    final cleanExt = extension.startsWith('.') ? extension : '.$extension';
    String pureName = baseName;
    if (pureName.toLowerCase().endsWith(cleanExt.toLowerCase())) {
      pureName = pureName.substring(0, pureName.length - cleanExt.length);
    }
    pureName = pureName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (pureName.isEmpty) pureName = 'Audio_Output';

    String candidate = '$pureName$cleanExt';
    File targetFile = File(p.join(directoryPath, candidate));
    int counter = 1;

    while (await targetFile.exists()) {
      candidate = '$pureName ($counter)$cleanExt';
      targetFile = File(p.join(directoryPath, candidate));
      counter++;
    }

    return candidate;
  }

  /// Creates a uniquely-named temporary processing file for atomic conversion staging.
  Future<File> createTemporaryProcessingFile({
    required String directoryPath,
    required String extension,
  }) async {
    final cleanExt = extension.startsWith('.') ? extension : '.$extension';
    final tempUuid = const Uuid().v4().substring(0, 8);
    final tempName =
        '.v2a_tmp_${DateTime.now().millisecondsSinceEpoch}_$tempUuid$cleanExt';
    final tempFile = File(p.join(directoryPath, tempName));
    if (await tempFile.exists()) {
      await tempFile.delete();
    }
    return tempFile;
  }

  /// Atomically finalizes the output file and indexes it with Android MediaStore when applicable.
  Future<File> finalizeOutputFile({
    required File tempFile,
    required String directoryPath,
    required String targetFileName,
    required String extension,
    bool allowExplicitOverwrite = false,
  }) async {
    if (!await tempFile.exists()) {
      throw FileSystemException(
        'Temporary conversion file not found',
        tempFile.path,
      );
    }

    final cleanExt = extension.startsWith('.') ? extension : '.$extension';
    String finalName = targetFileName;
    File finalDestination = File(p.join(directoryPath, finalName));

    if (!allowExplicitOverwrite && await finalDestination.exists()) {
      final pureName = p.basenameWithoutExtension(targetFileName);
      finalName = await resolveUniqueFileName(
        directoryPath: directoryPath,
        baseName: pureName,
        extension: cleanExt,
      );
      finalDestination = File(p.join(directoryPath, finalName));
    }

    final savedFile = await tempFile.rename(finalDestination.path);

    // Notify Android MediaScanner / MediaStore if running on Android
    if (!kIsWeb && Platform.isAndroid) {
      await _notifyAndroidMediaStore(savedFile.path, cleanExt);
    }

    return savedFile;
  }

  Future<void> _notifyAndroidMediaStore(String filePath, String ext) async {
    try {
      await _androidChannel.invokeMethod('scanMediaFile', {
        'path': filePath,
        'extension': ext,
      });
    } catch (_) {
      // Safe no-op in tests or when native method isn't registered
    }
  }

  /// Exports a file into public Android MediaStore Music/V2A collection on Scoped Storage devices.
  Future<String?> exportToAndroidPublicMusic(String filePath) async {
    if (kIsWeb || !Platform.isAndroid) return filePath;
    try {
      final uri = await _androidChannel.invokeMethod<String>(
        'exportToPublicMusic',
        {'path': filePath},
      );
      return uri;
    } catch (e) {
      debugPrint('[OutputManager] MediaStore export skipped: $e');
      return null;
    }
  }

  /// Safely cleans up abandoned temporary files from previous runs
  Future<int> cleanupAbandonedTempFiles(
    String directoryPath, {
    Duration minAge = const Duration(minutes: 2),
  }) async {
    int deletedCount = 0;
    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) return 0;
      final cutoff = DateTime.now().subtract(minAge);
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (name.startsWith('.v2a_tmp_') ||
              name.startsWith('.tmp_') ||
              name.startsWith('.v2a_write_test_')) {
            try {
              final stat = await entity.stat();
              if (stat.modified.isBefore(cutoff)) {
                await entity.delete();
                deletedCount++;
              }
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    return deletedCount;
  }

  /// Validates writability AND genuine available storage space against [estimatedBytes].
  Future<StorageCheckResult> verifyStorageDetailed({
    required String directoryPath,
    required int estimatedBytes,
  }) async {
    final writable = await _isWritable(Directory(directoryPath));
    if (!writable) {
      return StorageCheckResult(
        isWritable: false,
        hasEnoughSpace: false,
        availableBytes: 0,
        errorMessage: 'Destination folder is not writable: $directoryPath',
      );
    }

    final storageInfo =
        await StorageService().getDeviceStorageInfo(customPath: directoryPath);
    if (storageInfo.isVerified) {
      final requiredWithSafety =
          estimatedBytes > 0 ? estimatedBytes : (20 * 1024 * 1024);
      if (storageInfo.availableBytes < requiredWithSafety) {
        return StorageCheckResult(
          isWritable: true,
          hasEnoughSpace: false,
          availableBytes: storageInfo.availableBytes,
          errorMessage:
              'Insufficient storage space: ${StorageService.formatBytes(storageInfo.availableBytes)} free, need at least ${StorageService.formatBytes(requiredWithSafety)}',
        );
      }
      return StorageCheckResult(
        isWritable: true,
        hasEnoughSpace: true,
        availableBytes: storageInfo.availableBytes,
      );
    }

    // Storage capacity query unavailable (e.g. unit test sandbox): writability passed
    return const StorageCheckResult(
      isWritable: true,
      hasEnoughSpace: true,
      availableBytes: -1,
    );
  }

  /// Checks if folder is writable and has sufficient storage space.
  Future<bool> checkStorageSpace({
    required String directoryPath,
    required int estimatedBytes,
  }) async {
    final res = await verifyStorageDetailed(
      directoryPath: directoryPath,
      estimatedBytes: estimatedBytes,
    );
    return res.ok;
  }

  Future<bool> _isWritable(Directory dir) async {
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final nonce = const Uuid().v4().substring(0, 8);
      final testFile = File(
        p.join(
          dir.path,
          '.v2a_write_test_${DateTime.now().microsecondsSinceEpoch}_$nonce',
        ),
      );
      await testFile.writeAsString('test', flush: true);
      if (await testFile.exists()) {
        await testFile.delete();
      }
      return true;
    } catch (e) {
      debugPrint('[OutputManager] Directory not writable (${dir.path}): $e');
      return false;
    }
  }
}
