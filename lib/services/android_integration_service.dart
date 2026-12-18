import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'media_storage_bridge.dart';

class IncomingSharedMediaItem {
  final String contentUri;
  final String? filePath;
  final String displayName;
  final String mimeType;
  final int sizeBytes;

  const IncomingSharedMediaItem({
    required this.contentUri,
    this.filePath,
    required this.displayName,
    this.mimeType = '',
    this.sizeBytes = 0,
  });

  String get preferredRef =>
      (filePath != null && filePath!.isNotEmpty) ? filePath! : contentUri;

  factory IncomingSharedMediaItem.fromMap(Map<dynamic, dynamic> map) {
    return IncomingSharedMediaItem(
      contentUri: map['contentUri'] as String? ?? (map['filePath'] as String? ?? ''),
      filePath: map['filePath'] as String?,
      displayName: map['displayName'] as String? ?? 'shared_media',
      mimeType: map['mimeType'] as String? ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class AndroidIntegrationService {
  static const MethodChannel _intentChannel =
      MethodChannel('com.v2a.converter/intent');

  static final AndroidIntegrationService _instance =
      AndroidIntegrationService._internal();
  factory AndroidIntegrationService() => _instance;
  AndroidIntegrationService._internal();

  final _sharedMediaController =
      StreamController<List<IncomingSharedMediaItem>>.broadcast();
  Stream<List<IncomingSharedMediaItem>> get sharedMediaStream =>
      _sharedMediaController.stream;

  final _sharedFilesController = StreamController<List<String>>.broadcast();
  Stream<List<String>> get sharedFilesStream => _sharedFilesController.stream;

  bool _initialized = false;

  Future<List<IncomingSharedMediaItem>> initAndConsumeInitialSharedMedia() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    MediaStorageBridge().ensureInitialized();

    if (!_initialized) {
      _intentChannel.setMethodCallHandler((call) async {
        if (call.method == 'onSharedMedia' && call.arguments is List) {
          final items = (call.arguments as List)
              .whereType<Map>()
              .map((m) => IncomingSharedMediaItem.fromMap(m))
              .where((i) => i.contentUri.isNotEmpty)
              .toList();
          if (items.isNotEmpty) {
            _sharedMediaController.add(items);
            _sharedFilesController.add(items.map((e) => e.preferredRef).toList());
          }
        } else if (call.method == 'onSharedFiles' && call.arguments is List) {
          final list = (call.arguments as List)
              .map((e) => e.toString())
              .where((p) => p.isNotEmpty)
              .toList();
          if (list.isNotEmpty) {
            _sharedFilesController.add(list);
            _sharedMediaController.add(
              list
                  .map((p) => IncomingSharedMediaItem(
                        contentUri: p,
                        filePath: p.startsWith('content://') ? null : p,
                        displayName: p.split('/').last,
                      ))
                  .toList(),
            );
          }
        }
      });
      _initialized = true;
    }

    try {
      final raw = await _intentChannel.invokeMethod<List<dynamic>>(
        'getInitialSharedMedia',
      );
      if (raw != null && raw.isNotEmpty) {
        return raw
            .whereType<Map>()
            .map((m) => IncomingSharedMediaItem.fromMap(m))
            .where((i) => i.contentUri.isNotEmpty)
            .toList();
      }
    } catch (e) {
      debugPrint('[AndroidIntegration] Initial intent check skipped: $e');
    }
    return const [];
  }

  Future<List<String>> initAndConsumeInitialSharedFiles() async {
    final items = await initAndConsumeInitialSharedMedia();
    return items.map((e) => e.preferredRef).toList();
  }

  /// Requests notification permission only when not already permanently denied.
  /// Media permissions are handled cleanly by the in-app MediaPermissionWorkflow.
  Future<void> requestNotificationPermissionIfNeeded() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {}
  }

  Future<void> requestEssentialPermissions() =>
      requestNotificationPermissionIfNeeded();
}
