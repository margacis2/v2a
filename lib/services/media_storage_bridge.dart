import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../models/media_asset.dart';

enum MediaPermissionState {
  granted,
  partial,
  denied,
  permanentlyDenied,
}

class MediaPermissionStatus {
  final int sdkInt;
  final bool videoGranted;
  final bool audioGranted;
  final bool partialVisualGranted;
  final bool hasAnyVisualAccess;
  final bool hasAnyMediaAccess;
  final bool isFullAccess;
  final bool isPartialAccess;
  final bool shouldShowRationale;
  final bool hasAskedBefore;
  final bool permanentlyDenied;
  final MediaPermissionState state;

  const MediaPermissionStatus({
    required this.sdkInt,
    required this.videoGranted,
    required this.audioGranted,
    required this.partialVisualGranted,
    required this.hasAnyVisualAccess,
    required this.hasAnyMediaAccess,
    required this.isFullAccess,
    required this.isPartialAccess,
    required this.shouldShowRationale,
    required this.hasAskedBefore,
    required this.permanentlyDenied,
    required this.state,
  });

  factory MediaPermissionStatus.granted() => const MediaPermissionStatus(
        sdkInt: 33,
        videoGranted: true,
        audioGranted: true,
        partialVisualGranted: false,
        hasAnyVisualAccess: true,
        hasAnyMediaAccess: true,
        isFullAccess: true,
        isPartialAccess: false,
        shouldShowRationale: false,
        hasAskedBefore: true,
        permanentlyDenied: false,
        state: MediaPermissionState.granted,
      );

  factory MediaPermissionStatus.fromMap(Map<dynamic, dynamic> map) {
    final statusStr = map['status'] as String? ?? 'denied';
    final state = MediaPermissionState.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => MediaPermissionState.denied,
    );
    return MediaPermissionStatus(
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 33,
      videoGranted: map['videoGranted'] == true,
      audioGranted: map['audioGranted'] == true,
      partialVisualGranted: map['partialVisualGranted'] == true,
      hasAnyVisualAccess: map['hasAnyVisualAccess'] == true,
      hasAnyMediaAccess: map['hasAnyMediaAccess'] == true,
      isFullAccess: map['isFullAccess'] == true,
      isPartialAccess: map['isPartialAccess'] == true,
      shouldShowRationale: map['shouldShowRationale'] == true,
      hasAskedBefore: map['hasAskedBefore'] == true,
      permanentlyDenied: map['permanentlyDenied'] == true,
      state: state,
    );
  }
}

class PickedSafDocument {
  final String contentUri;
  final String? filePath;
  final String displayName;
  final String mimeType;
  final MediaCategory category;
  final int sizeBytes;
  final int durationMs;

  const PickedSafDocument({
    required this.contentUri,
    this.filePath,
    required this.displayName,
    required this.mimeType,
    required this.category,
    required this.sizeBytes,
    required this.durationMs,
  });
}

class MediaStorageBridge {
  static const MethodChannel _mediaChannel =
      MethodChannel('com.v2a.converter/media');

  static final MediaStorageBridge _instance = MediaStorageBridge._internal();
  factory MediaStorageBridge() => _instance;
  MediaStorageBridge._internal();

  final StreamController<bool> _pipController = StreamController<bool>.broadcast();
  Stream<bool> get pipModeStream => _pipController.stream;
  bool _handlerRegistered = false;

  void ensureInitialized() {
    if (_handlerRegistered || kIsWeb || !Platform.isAndroid) return;
    _mediaChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') {
        _pipController.add(call.arguments == true);
      }
    });
    _handlerRegistered = true;
  }

  Future<MediaPermissionStatus> checkMediaPermissions() async {
    if (kIsWeb || !Platform.isAndroid) {
      return MediaPermissionStatus.granted();
    }
    try {
      final raw = await _mediaChannel.invokeMethod<Map<dynamic, dynamic>>(
        'checkMediaPermissions',
      );
      if (raw != null) return MediaPermissionStatus.fromMap(raw);
    } catch (_) {}
    return const MediaPermissionStatus(
      sdkInt: 33,
      videoGranted: false,
      audioGranted: false,
      partialVisualGranted: false,
      hasAnyVisualAccess: false,
      hasAnyMediaAccess: false,
      isFullAccess: false,
      isPartialAccess: false,
      shouldShowRationale: false,
      hasAskedBefore: false,
      permanentlyDenied: false,
      state: MediaPermissionState.denied,
    );
  }

  Future<MediaPermissionStatus> requestMediaPermissions({
    bool includeNotifications = false,
  }) async {
    if (kIsWeb || !Platform.isAndroid) {
      return MediaPermissionStatus.granted();
    }
    try {
      final raw = await _mediaChannel.invokeMethod<Map<dynamic, dynamic>>(
        'requestMediaPermissions',
        {'includeNotifications': includeNotifications},
      );
      if (raw != null) return MediaPermissionStatus.fromMap(raw);
    } catch (_) {}
    return checkMediaPermissions();
  }

  Future<void> openAppSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _mediaChannel.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> queryMediaStore({
    String category = 'all',
    int offset = 0,
    int limit = 80,
    String? bucket,
    String? query,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    try {
      final raw = await _mediaChannel.invokeMethod<List<dynamic>>(
        'queryMediaStore',
        {
          'category': category,
          'offset': offset,
          'limit': limit,
          'bucket': bucket,
          'query': query,
        },
      );
      if (raw == null) return const [];
      return raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<MediaFolderGroup>> queryMediaFolders() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    try {
      final raw = await _mediaChannel.invokeMethod<List<dynamic>>('queryMediaFolders');
      if (raw == null) return const [];
      return raw.whereType<Map>().map((m) {
        final modSec = (m['latestModifiedSec'] as num?)?.toInt() ?? 0;
        return MediaFolderGroup(
          name: m['name'] as String? ?? 'Storage',
          bucketId: m['bucketId'] as String? ?? 'Storage',
          relativePath: m['relativePath'] as String? ?? '',
          volumeName: m['volumeName'] as String? ?? 'external',
          videoCount: (m['videoCount'] as num?)?.toInt() ?? 0,
          audioCount: (m['audioCount'] as num?)?.toInt() ?? 0,
          totalCount: (m['totalCount'] as num?)?.toInt() ?? 0,
          latestModifiedAt: DateTime.fromMillisecondsSinceEpoch(modSec * 1000),
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> getOrCreateThumbnail({
    required String uri,
    required bool isVideo,
    int modifiedSec = 0,
  }) async {
    if (kIsWeb || !Platform.isAndroid || uri.isEmpty) return null;
    try {
      return await _mediaChannel.invokeMethod<String>('getOrCreateThumbnail', {
        'uri': uri,
        'isVideo': isVideo,
        'modifiedSec': modifiedSec,
      });
    } catch (_) {
      return null;
    }
  }

  Future<MediaAvailability> checkUriAvailability(String uriOrPath) async {
    if (uriOrPath.isEmpty) return MediaAvailability.missing;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final status = await _mediaChannel.invokeMethod<String>(
          'checkUriAvailability',
          {'uri': uriOrPath},
        );
        return switch (status) {
          'available' => MediaAvailability.available,
          'permissionRevoked' => MediaAvailability.permissionRevoked,
          _ => MediaAvailability.missing,
        };
      } catch (_) {}
    }
    try {
      return await File(uriOrPath).exists()
          ? MediaAvailability.available
          : MediaAvailability.missing;
    } catch (_) {
      return MediaAvailability.missing;
    }
  }

  /// Launches Android SAF (`ACTION_OPEN_DOCUMENT`) with persistable permissions on Android,
  /// or `FilePicker` on Desktop platforms.
  Future<List<PickedSafDocument>> pickDocumentsSaf({
    bool allowMultiple = true,
    List<String> mimeTypes = const ['video/*', 'audio/*'],
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _mediaChannel.invokeMethod<List<dynamic>>(
          'pickSafDocuments',
          {
            'allowMultiple': allowMultiple,
            'mimeType': '*/*',
            'mimeTypes': mimeTypes,
          },
        );
        if (raw == null) return const [];
        return raw.whereType<Map>().map((m) {
          final cat = m['category'] == 'video'
              ? MediaCategory.video
              : MediaCategory.audio;
          return PickedSafDocument(
            contentUri: m['contentUri'] as String? ?? '',
            filePath: m['filePath'] as String?,
            displayName: m['displayName'] as String? ?? 'media',
            mimeType: m['mimeType'] as String? ?? '',
            category: cat,
            sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
            durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
          );
        }).where((d) => d.contentUri.isNotEmpty).toList();
      } catch (_) {
        return const [];
      }
    }

    // Desktop fallback
    try {
      final allowed = const [
        'mp4', 'mkv', 'mov', 'avi', 'webm', 'flv', '3gp', 'mpeg', 'mpg', 'ts', 'm4v', 'wmv',
        'mp3', 'aac', 'm4a', 'wav', 'flac', 'ogg', 'opus', 'aiff', 'aif',
      ];
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: allowed,
      );
      return files.where((f) => f.path != null).map((f) {
        final path = f.path!;
        final ext = p.extension(path).toLowerCase().replaceAll('.', '');
        final isVideo = MediaAsset.videoExtensions.contains(ext);
        return PickedSafDocument(
          contentUri: path,
          filePath: path,
          displayName: f.name,
          mimeType: isVideo ? 'video/$ext' : 'audio/$ext',
          category: isVideo ? MediaCategory.video : MediaCategory.audio,
          sizeBytes: File(path).existsSync() ? File(path).lengthSync() : 0,
          durationMs: 0,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<PickedSafDocument?> pickSubtitleSaf() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final m = await _mediaChannel.invokeMethod<Map<dynamic, dynamic>>(
          'pickSafSubtitle',
        );
        if (m == null) return null;
        final uri = m['contentUri'] as String? ?? '';
        if (uri.isEmpty) return null;
        return PickedSafDocument(
          contentUri: uri,
          filePath: m['filePath'] as String?,
          displayName: m['displayName'] as String? ?? 'subtitle.srt',
          mimeType: m['mimeType'] as String? ?? 'application/x-subrip',
          category: MediaCategory.audio,
          sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
          durationMs: 0,
        );
      } catch (_) {
        return null;
      }
    }

    try {
      final f = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['srt', 'vtt', 'ass', 'ssa'],
      );
      final path = f?.path;
      if (path == null) return null;
      return PickedSafDocument(
        contentUri: path,
        filePath: path,
        displayName: f?.name ?? p.basename(path),
        mimeType: 'application/x-subrip',
        category: MediaCategory.audio,
        sizeBytes: File(path).existsSync() ? File(path).lengthSync() : 0,
        durationMs: 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> pickSafOutputDirectory() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        return await _mediaChannel.invokeMethod<String>('pickSafOutputDirectory');
      } catch (_) {}
    }
    return FilePicker.getDirectoryPath();
  }

  Future<String?> getPersistedSafOutputDirectory() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _mediaChannel.invokeMethod<String>('getPersistedSafOutputDirectory');
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSafOutputDirectory() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _mediaChannel.invokeMethod('clearSafOutputDirectory');
    } catch (_) {}
  }

  Future<String?> writeFileToSafTree({
    required String treeUri,
    required String sourcePath,
    required String targetName,
    required String mimeType,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _mediaChannel.invokeMethod<String>('writeFileToSafTree', {
        'treeUri': treeUri,
        'sourcePath': sourcePath,
        'targetName': targetName,
        'mimeType': mimeType,
      });
    } catch (_) {
      return null;
    }
  }

  Future<String?> readTextFromUri(String uriOrPath) async {
    if (!kIsWeb && Platform.isAndroid && uriOrPath.startsWith('content://')) {
      try {
        return await _mediaChannel.invokeMethod<String>(
          'readTextFromUri',
          {'uri': uriOrPath},
        );
      } catch (_) {}
    }
    try {
      final f = File(uriOrPath);
      if (await f.exists()) return await f.readAsString();
    } catch (_) {}
    return null;
  }

  Future<String?> copyContentUriToTemp(String uri, {String? fileNameHint}) async {
    if (!kIsWeb && Platform.isAndroid && uri.startsWith('content://')) {
      try {
        return await _mediaChannel.invokeMethod<String>(
          'copyContentUriToTemp',
          {
            'uri': uri,
            if (fileNameHint != null) 'fileName': fileNameHint,
          },
        );
      } catch (_) {}
    }
    return uri;
  }

  Future<bool> overwriteSafUriFromFile({
    required String uri,
    required String sourcePath,
  }) async {
    if (kIsWeb || !Platform.isAndroid || !uri.startsWith('content://')) {
      return false;
    }
    try {
      return await _mediaChannel.invokeMethod<bool>(
            'overwriteSafUriFromFile',
            {'uri': uri, 'sourcePath': sourcePath},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Reliably deletes local files, SAF document URIs, or MediaStore URIs
  /// (using Android 11+ MediaStore.createDeleteRequest confirmation dialog when required).
  Future<({List<String> deleted, List<String> failed})> deleteMediaUris(
    List<String> uris,
  ) async {
    if (uris.isEmpty) return (deleted: const <String>[], failed: const <String>[]);
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _mediaChannel.invokeMethod<Map<dynamic, dynamic>>(
          'deleteMediaUris',
          {'uris': uris},
        );
        if (raw != null) {
          final del = (raw['deleted'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
          final fail = (raw['failed'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
          return (deleted: del, failed: fail);
        }
      } catch (_) {}
    }

    final del = <String>[];
    final fail = <String>[];
    for (final ref in uris) {
      if (ref.startsWith('content://')) {
        fail.add(ref);
        continue;
      }
      try {
        final f = File(ref);
        if (!await f.exists()) {
          del.add(ref);
        } else {
          await f.delete();
          if (!await f.exists()) {
            del.add(ref);
          } else {
            fail.add(ref);
          }
        }
      } catch (_) {
        fail.add(ref);
      }
    }
    return (deleted: del, failed: fail);
  }

  Future<bool> isPipSupported() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await _mediaChannel.invokeMethod<bool>('isPipSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> enterPipMode({int width = 16, int height = 9}) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    ensureInitialized();
    try {
      return await _mediaChannel.invokeMethod<bool>(
            'enterPipMode',
            {'width': width, 'height': height},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<double> getBrightness() async {
    if (kIsWeb || !Platform.isAndroid) return -1.0;
    try {
      final b = await _mediaChannel.invokeMethod<num>('getBrightness');
      return b?.toDouble() ?? -1.0;
    } catch (_) {
      return -1.0;
    }
  }

  Future<void> setBrightness(double brightness) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _mediaChannel.invokeMethod('setBrightness', {'brightness': brightness});
    } catch (_) {}
  }
}
