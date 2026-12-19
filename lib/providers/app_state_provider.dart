import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/conversion_config.dart';
import '../models/media_file.dart';
import '../models/performance_stats.dart';
import '../services/performance_monitor_service.dart';
import '../services/storage_service.dart';

enum ResourceProfileMode {
  auto('Auto (Adaptive)'),
  lowMemory('Low Memory (<=4 GB)'),
  balanced('Balanced (6–8 GB)'),
  performance('Performance (8+ GB)');

  final String label;
  const ResourceProfileMode(this.label);
}

enum AppThemePreference {
  system('System'),
  light('Light'),
  dark('Dark'),
  amoled('AMOLED Black');

  final String label;
  const AppThemePreference(this.label);
}

class AppStateProvider extends ChangeNotifier {
  static const String _keyThemeMode = 'v2a_theme_mode';
  static const String _keyThemePref = 'v2a_theme_preference';
  static const String _keyOnboardingDone = 'v2a_onboarding_completed';
  static const String _keyDefaultFormat = 'v2a_default_format';
  static const String _keyDefaultBitrate = 'v2a_default_bitrate';
  static const String _keyAutoUpdateCheck = 'v2a_auto_update_check';
  static const String _keyShowResourceMonitor = 'v2a_show_resource_monitor';
  static const String _keyResourceProfile = 'v2a_resource_profile';

  AppThemePreference _themePreference = AppThemePreference.system;
  AppThemePreference get themePreference => _themePreference;

  ThemeMode get themeMode {
    switch (_themePreference) {
      case AppThemePreference.light:
        return ThemeMode.light;
      case AppThemePreference.dark:
      case AppThemePreference.amoled:
        return ThemeMode.dark;
      case AppThemePreference.system:
        return ThemeMode.system;
    }
  }

  bool get isAmoledBlack => _themePreference == AppThemePreference.amoled;

  bool _isOnboardingCompleted = false;
  bool get isOnboardingCompleted => _isOnboardingCompleted;

  AudioFormat _defaultFormat = AudioFormat.mp3;
  AudioFormat get defaultFormat => _defaultFormat;

  int _defaultBitrate = 192;
  int get defaultBitrate => _defaultBitrate;

  bool _autoCheckUpdates = true;
  bool get autoCheckUpdates => _autoCheckUpdates;

  bool _showResourceMonitor = true;
  bool get showResourceMonitor => _showResourceMonitor;

  ResourceProfileMode _resourceProfile = ResourceProfileMode.auto;
  ResourceProfileMode get resourceProfile => _resourceProfile;

  final List<MediaFile> _selectedFiles = [];
  List<MediaFile> get selectedFiles => List.unmodifiable(_selectedFiles);

  PerformanceStats _performanceStats = const PerformanceStats();
  PerformanceStats get performanceStats => _performanceStats;

  StreamSubscription<PerformanceStats>? _statsSubscription;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();

    final prefStr = prefs.getString(_keyThemePref);
    if (prefStr != null) {
      _themePreference = AppThemePreference.values.firstWhere(
        (t) => t.name == prefStr,
        orElse: () => AppThemePreference.system,
      );
    } else {
      final legacyStr = prefs.getString(_keyThemeMode);
      if (legacyStr == 'light') _themePreference = AppThemePreference.light;
      if (legacyStr == 'dark') _themePreference = AppThemePreference.dark;
    }

    _isOnboardingCompleted = prefs.getBool(_keyOnboardingDone) ?? false;

    final formatStr = prefs.getString(_keyDefaultFormat);
    if (formatStr != null) {
      _defaultFormat = AudioFormat.values.firstWhere(
        (f) => f.name == formatStr,
        orElse: () => AudioFormat.mp3,
      );
    }

    _defaultBitrate = prefs.getInt(_keyDefaultBitrate) ?? 192;
    _autoCheckUpdates = prefs.getBool(_keyAutoUpdateCheck) ?? true;
    _showResourceMonitor = prefs.getBool(_keyShowResourceMonitor) ?? true;
    final profileStr = prefs.getString(_keyResourceProfile);
    if (profileStr != null) {
      _resourceProfile = ResourceProfileMode.values.firstWhere(
        (p) => p.name == profileStr,
        orElse: () => ResourceProfileMode.auto,
      );
    }
    notifyListeners();
  }

  void startPerformanceMonitoring() {
    final monitor = PerformanceMonitorService();
    monitor.startMonitoring();
    _statsSubscription?.cancel();
    _statsSubscription = monitor.statsStream.listen((stats) async {
      final thermal = await StorageService().getThermalStatus();
      _performanceStats = PerformanceStats(
        appRamUsedMb: stats.appRamUsedMb,
        totalPhysicalRamMb: stats.totalPhysicalRamMb,
        availablePhysicalRamMb: stats.availablePhysicalRamMb,
        systemRamUsagePercent: stats.systemRamUsagePercent,
        processingSpeedRatio: stats.processingSpeedRatio,
        readSpeedMbPerSec: stats.readSpeedMbPerSec,
        elapsedTime: stats.elapsedTime,
        estimatedRemainingTime: stats.estimatedRemainingTime,
        thermalStatus: thermal,
      );
      notifyListeners();
    });
  }

  void stopPerformanceMonitoring() {
    _statsSubscription?.cancel();
    _statsSubscription = null;
    PerformanceMonitorService().stopMonitoring();
  }

  Future<void> setThemePreference(AppThemePreference preference) async {
    _themePreference = preference;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemePref, preference.name);
    await prefs.setString(_keyThemeMode, themeMode.name);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    switch (mode) {
      case ThemeMode.light:
        await setThemePreference(AppThemePreference.light);
        break;
      case ThemeMode.dark:
        await setThemePreference(AppThemePreference.dark);
        break;
      case ThemeMode.system:
        await setThemePreference(AppThemePreference.system);
        break;
    }
  }

  Future<void> setOnboardingCompleted(bool value) async {
    _isOnboardingCompleted = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyOnboardingDone, value);
    notifyListeners();
  }

  Future<void> setDefaultFormat(AudioFormat format) async {
    _defaultFormat = format;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultFormat, format.name);
    notifyListeners();
  }

  Future<void> setDefaultBitrate(int bitrate) async {
    _defaultBitrate = bitrate;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyDefaultBitrate, bitrate);
    notifyListeners();
  }

  Future<void> setAutoCheckUpdates(bool enabled) async {
    _autoCheckUpdates = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoUpdateCheck, enabled);
    notifyListeners();
  }

  Future<void> setShowResourceMonitor(bool show) async {
    _showResourceMonitor = show;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowResourceMonitor, show);
    notifyListeners();
  }

  Future<void> setResourceProfile(ResourceProfileMode profile) async {
    _resourceProfile = profile;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyResourceProfile, profile.name);
    notifyListeners();
  }

  void setSelectedFiles(List<MediaFile> files) {
    _selectedFiles.clear();
    _selectedFiles.addAll(files);
    notifyListeners();
  }

  void addSelectedFile(MediaFile file) {
    _selectedFiles.add(file);
    notifyListeners();
  }

  void removeSelectedFile(String path) {
    _selectedFiles.removeWhere((f) => f.path == path);
    notifyListeners();
  }

  void clearSelectedFiles() {
    _selectedFiles.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _statsSubscription?.cancel();
    super.dispose();
  }
}
