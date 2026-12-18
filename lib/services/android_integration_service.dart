import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class AndroidIntegrationService {
  static const MethodChannel _intentChannel =
      MethodChannel('com.v2a.converter/intent');

  static final AndroidIntegrationService _instance =
      AndroidIntegrationService._internal();
  factory AndroidIntegrationService() => _instance;
  AndroidIntegrationService._internal();

  final _sharedFilesController = StreamController<List<String>>.broadcast();
  Stream<List<String>> get sharedFilesStream => _sharedFilesController.stream;

  bool _initialized = false;

  Future<List<String>> initAndConsumeInitialSharedFiles() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    if (!_initialized) {
      _intentChannel.setMethodCallHandler((call) async {
        if (call.method == 'onSharedFiles' && call.arguments is List) {
          final list = (call.arguments as List)
              .map((e) => e.toString())
              .where((p) => p.isNotEmpty)
              .toList();
          if (list.isNotEmpty) {
            _sharedFilesController.add(list);
          }
        }
      });
      _initialized = true;
    }

    try {
      final initial = await _intentChannel.invokeMethod<List<dynamic>>(
        'getInitialSharedFiles',
      );
      if (initial != null) {
        return initial.map((e) => e.toString()).where((p) => p.isNotEmpty).toList();
      }
    } catch (e) {
      debugPrint('[AndroidIntegration] Initial intent check skipped: $e');
    }
    return const [];
  }

  /// Requests only necessary runtime permissions cleanly on Android 13+.
  Future<void> requestEssentialPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {}
  }
}
