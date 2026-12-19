import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../models/app_info.dart';
import '../models/conversion_config.dart';
import '../providers/app_state_provider.dart';
import '../services/feedback_service.dart';
import '../services/job_queue_service.dart';
import '../services/media_metadata_service.dart';
import '../services/media_storage_bridge.dart';
import '../services/output_manager.dart';
import '../services/storage_service.dart';
import '../services/waveform_service.dart';
import '../widgets/device_resource_panel.dart';
import '../widgets/github_update_card.dart';
import 'onboarding_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  DeviceStorageInfo? _deviceStorage;
  FolderStorageInfo? _folderStorage;
  String _outputDirPath = '';
  String? _safOutputUri;
  bool _isCleaningCache = false;

  @override
  void initState() {
    super.initState();
    _loadStorageInfo();
  }

  Future<void> _loadStorageInfo() async {
    final dir = await OutputManager().getActiveOutputDirectory();
    final deviceInfo = await StorageService().getDeviceStorageInfo(customPath: dir.path);
    final folderInfo = await StorageService().getFolderStorageInfo(dir.path);
    final safUri = await MediaStorageBridge().getPersistedSafOutputDirectory();
    if (mounted) {
      setState(() {
        _deviceStorage = deviceInfo;
        _folderStorage = folderInfo;
        _outputDirPath = dir.path;
        _safOutputUri = safUri;
      });
    }
  }

  Future<void> _chooseSafOutputDirectory() async {
    final picked = await MediaStorageBridge().pickSafOutputDirectory();
    if (picked == null || picked.isEmpty) return;
    if (!Platform.isAndroid) {
      await OutputManager().setCustomOutputDirectory(picked);
    }
    await _loadStorageInfo();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Custom output folder configured.')),
      );
    }
  }

  Future<void> _resetOutputDirectory() async {
    await MediaStorageBridge().clearSafOutputDirectory();
    await OutputManager().resetToDefaultOutputDirectory();
    await _loadStorageInfo();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reset to default V2A output folder.')),
      );
    }
  }

  Future<void> _clearCaches() async {
    setState(() => _isCleaningCache = true);
    var cleanedCount = 0;

    try {
      await WaveformService().clearCache();
      await OutputManager().cleanupAbandonedTempFiles(_outputDirPath);
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list()) {
          final name = entity.path.toLowerCase();
          if (name.contains('v2a_thumb') || name.contains('.tmp')) {
            await entity.delete(recursive: true);
            cleanedCount++;
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isCleaningCache = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cleared waveform & temporary caches ($cleanedCount temp items).')),
      );
      _loadStorageInfo();
    }
  }

  Future<void> _showDiagnosticsDialog() async {
    final info = await MediaMetadataService().probeCapabilities();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('FFmpeg & Device Diagnostics'),
        content: SingleChildScrollView(
          child: Text(
            info.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appState = Provider.of<AppStateProvider>(context);
    final queue = Provider.of<JobQueueService>(context);
    final feedback = Provider.of<FeedbackService>(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings & About V2A')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // 1. Theme Appearance (Light, Dark, AMOLED Black, System)
          Text('Appearance', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SegmentedButton<AppThemePreference>(
            showSelectedIcon: false,
            segments: AppThemePreference.values
                .map(
                  (pref) => ButtonSegment<AppThemePreference>(
                    value: pref,
                    label: Text(
                      pref == AppThemePreference.amoled ? 'AMOLED' : pref.label.split(' ').first,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                )
                .toList(),
            selected: {appState.themePreference},
            onSelectionChanged: (sel) {
              if (sel.isNotEmpty) appState.setThemePreference(sel.first);
            },
          ),
          const SizedBox(height: 18),

          // 2. Conversion Defaults & Concurrency
          Text('Conversion Studio Defaults', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Default Output Format',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                        ),
                      ),
                      const SizedBox(width: 12),
                      DropdownButton<AudioFormat>(
                        value: appState.defaultFormat,
                        underline: const SizedBox.shrink(),
                        items: AudioFormat.values
                            .map((f) => DropdownMenuItem(value: f, child: Text(f.extension.toUpperCase())))
                            .toList(),
                        onChanged: (fmt) {
                          if (fmt != null) {
                            appState.setDefaultFormat(fmt);
                            appState.setDefaultBitrate(fmt.defaultBitrate);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Parallel Conversion Workers', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                            Text('${queue.maxConcurrency} concurrent FFmpeg job(s)', style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      DropdownButton<int>(
                        value: queue.maxConcurrency.clamp(1, 4),
                        underline: const SizedBox.shrink(),
                        items: const [1, 2, 3, 4]
                            .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                            .toList(),
                        onChanged: (n) {
                          if (n != null) queue.setMaxConcurrency(n);
                        },
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  title: const Text('Haptic Feedback'),
                  value: feedback.hapticsEnabled,
                  onChanged: feedback.setHapticsEnabled,
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          // 3. Real-Time Device Resource Monitor & Adaptive Profile
          Text('Device Resources & Profile', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const DeviceResourcePanel(),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Show Resource Monitor Panel'),
                  subtitle: const Text('Display RAM, memory, CPU & thermal telemetry'),
                  value: appState.showResourceMonitor,
                  onChanged: appState.setShowResourceMonitor,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Memory & Concurrency Profile', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                      ),
                      DropdownButton<ResourceProfileMode>(
                        value: appState.resourceProfile,
                        underline: const SizedBox.shrink(),
                        items: ResourceProfileMode.values
                            .map((m) => DropdownMenuItem(value: m, child: Text(m.label, style: const TextStyle(fontSize: 12))))
                            .toList(),
                        onChanged: (m) {
                          if (m != null) appState.setResourceProfile(m);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          // 4. Storage & Engine Maintenance
          Text('Storage & Diagnostics', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('Output Folder'),
                  subtitle: Text(
                    _safOutputUri != null
                        ? 'SAF Export Tree: $_safOutputUri'
                        : (_outputDirPath.isEmpty ? 'Resolving...' : _outputDirPath),
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      if (_safOutputUri != null)
                        IconButton(
                          tooltip: 'Reset to default folder',
                          onPressed: _resetOutputDirectory,
                          icon: const Icon(Icons.restart_alt_rounded, size: 20),
                        ),
                      IconButton(
                        tooltip: 'Choose Output Folder (SAF)',
                        onPressed: _chooseSafOutputDirectory,
                        icon: const Icon(Icons.drive_folder_upload_outlined, size: 20),
                      ),
                    ],
                  ),
                  onTap: _chooseSafOutputDirectory,
                ),
                if (_deviceStorage != null && _folderStorage != null)
                  ListTile(
                    leading: const Icon(Icons.sd_storage_outlined),
                    title: const Text('Free Space & Library Size'),
                    subtitle: Text(
                      '${_deviceStorage!.availableFormatted} free • '
                      '${_folderStorage!.sizeFormatted} (${_folderStorage!.fileCount} files)',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.cleaning_services_outlined),
                  title: const Text('Clear Waveform & Temp Caches'),
                  trailing: _isCleaningCache
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: _isCleaningCache ? null : _clearCaches,
                ),
                ListTile(
                  leading: const Icon(Icons.developer_board_rounded),
                  title: const Text('FFmpeg & Codec Capabilities'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _showDiagnosticsDialog,
                ),
                if (Platform.isAndroid || Platform.isIOS)
                  ListTile(
                    leading: const Icon(Icons.slideshow_rounded),
                    title: const Text('Replay Welcome Walkthrough'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const OnboardingScreen(isReplay: true)),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          // 4. Privacy & Offline Guarantee
          Card(
            elevation: 0,
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.3),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: const Padding(
              padding: EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_outlined, size: 22),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Offline-First & Private: All conversions, waveform analysis, and tag editing happen locally on your device. No analytics, ads, telemetry, or media uploads. Network is only used for official GitHub release checks.',
                      style: TextStyle(fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 18),
          // 5. About V2A & GitHub Updater (Mandatory Phase 11)
          const GitHubUpdateCard(),

          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: () {
                showLicensePage(
                  context: context,
                  applicationName: AppInfo.appTitle,
                  applicationVersion: AppInfo.fullVersion,
                  applicationLegalese: 'Open-Source Software • GNU GPLv3 / LGPL Components',
                );
              },
              child: const Text('View Open-Source Licenses'),
            ),
          ),
        ],
      ),
    );
  }
}
