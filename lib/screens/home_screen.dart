import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_info.dart';
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import '../services/audio_player_service.dart';
import '../services/database_service.dart';
import '../services/github_update_service.dart';
import '../services/job_queue_service.dart';
import '../services/media_repository.dart';
import '../services/output_manager.dart';
import '../services/storage_service.dart';
import '../utils/app_transitions.dart';
import '../widgets/permission_gate_card.dart';
import 'active_jobs_screen.dart';
import 'ai_studio_screen.dart';
import 'audio_player_screen.dart';
import 'file_picker_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';
import 'standalone_trimmer_screen.dart';
import 'video_player_screen.dart';
import 'voice_recorder_sheet.dart';

class HomeScreen extends StatefulWidget {
  final bool embeddedInShell;
  final VoidCallback? onOpenVideo;
  final VoidCallback? onOpenAudio;
  final VoidCallback? onOpenConvert;
  final VoidCallback? onOpenEditor;
  final ValueChanged<ConversionPreset>? onOpenPreset;
  final ValueChanged<AudioFormat>? onOpenFormat;
  final VoidCallback? onOpenQueue;
  final VoidCallback? onOpenLibrary;
  final VoidCallback? onOpenSettings;

  const HomeScreen({
    super.key,
    this.embeddedInShell = false,
    this.onOpenVideo,
    this.onOpenAudio,
    this.onOpenConvert,
    this.onOpenEditor,
    this.onOpenPreset,
    this.onOpenFormat,
    this.onOpenQueue,
    this.onOpenLibrary,
    this.onOpenSettings,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DeviceStorageInfo? _deviceStorage;
  FolderStorageInfo? _folderStorage;
  List<ConversionJob> _recentJobs = const [];

  static const List<ConversionPreset> _quickPresets = [
    ConversionPreset.fastestCompatible,
    ConversionPreset.bestQuality,
    ConversionPreset.music,
    ConversionPreset.voiceSpeech,
    ConversionPreset.losslessMaster,
  ];

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    final activeDir = await OutputManager().getActiveOutputDirectory();
    final deviceInfo = await StorageService().getDeviceStorageInfo(customPath: activeDir.path);
    final folderInfo = await StorageService().getFolderStorageInfo(activeDir.path);
    final recent = await DatabaseService().getHistory();
    if (mounted) {
      setState(() {
        _deviceStorage = deviceInfo;
        _folderStorage = folderInfo;
        _recentJobs = recent.where((j) => j.status == JobStatus.completed).take(5).toList();
      });
    }
  }

  void _triggerConvert() {
    if (widget.onOpenConvert != null) {
      widget.onOpenConvert!();
      return;
    }
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const FilePickerScreen(isBatchMode: false)),
    );
  }

  void _triggerEditor() {
    if (widget.onOpenEditor != null) {
      widget.onOpenEditor!();
      return;
    }
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const StandaloneTrimmerScreen()),
    );
  }

  void _triggerQueue() {
    if (widget.onOpenQueue != null) {
      widget.onOpenQueue!();
      return;
    }
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const ActiveJobsScreen()),
    );
  }

  void _triggerLibrary() {
    if (widget.onOpenLibrary != null) {
      widget.onOpenLibrary!();
      return;
    }
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const HistoryScreen()),
    );
  }

  void _triggerSettings() {
    if (widget.onOpenSettings != null) {
      widget.onOpenSettings!();
      return;
    }
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const SettingsScreen()),
    );
  }

  Future<void> _playRecent(ConversionJob job) async {
    if (job.finalOutputPath.isEmpty) return;
    final ok = await AudioPlayerService().playSingleFile(job.finalOutputPath);
    if (ok && mounted) {
      await AudioPlayerScreen.open(context, filePath: job.finalOutputPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final queue = Provider.of<JobQueueService>(context);
    final updater = Provider.of<GitHubUpdateService?>(context);
    final activeCount = queue.activeJobCount;
    final runningJobs = queue.jobs.where((j) => j.status.isRunningStage).toList();
    final hasUpdate = updater?.lastResult?.hasUpdate ?? false;

    final body = RefreshIndicator(
      onRefresh: () async {
        await _loadDashboardData();
        await MediaRepository().syncDeviceAndOutputLibraries();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          if (!kIsWeb && Platform.isAndroid)
            ListenableBuilder(
              listenable: MediaRepository(),
              builder: (context, _) {
                final repo = MediaRepository();
                if (repo.permissionStatus.isFullAccess) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: PermissionGateCard(
                    status: repo.permissionStatus,
                    compact: true,
                    onGrantPressed: () => repo.requestMediaPermissions(),
                    onOpenSettings: () => repo.openPermissionSettings(),
                    onImportSaf: () async {
                      final picked = await repo.importViaSaf(allowMultiple: true);
                      if (picked.isNotEmpty && mounted) {
                        if (picked.first.isVideo) {
                          widget.onOpenVideo?.call();
                        } else {
                          widget.onOpenAudio?.call();
                        }
                      }
                    },
                  ),
                );
              },
            ),
          if (hasUpdate) ...[
            Card(
              elevation: 0,
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                leading: Icon(Icons.new_releases_rounded, color: theme.colorScheme.primary),
                title: Text(
                  'V2A ${updater!.lastResult!.release?.tagName ?? ''} available',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                subtitle: const Text('Tap to view changelog & verified APK update', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _triggerSettings,
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Primary Shortcuts: Video, Audio, Convert & Editor
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _StudioHeroActionCard(
                  icon: Icons.audiotrack_rounded,
                  title: 'Convert Media',
                  subtitle: 'Video -> Audio, Batch & EQ',
                  color: theme.colorScheme.primary,
                  onColor: theme.colorScheme.onPrimary,
                  onTap: _triggerConvert,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: _StudioHeroActionCard(
                  icon: Icons.graphic_eq_rounded,
                  title: 'Audio Editor',
                  subtitle: 'Waveform & Cut',
                  color: theme.colorScheme.secondaryContainer,
                  onColor: theme.colorScheme.onSecondaryContainer,
                  onTap: _triggerEditor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: widget.onOpenVideo ?? _triggerLibrary,
                  icon: const Icon(Icons.video_library_rounded, size: 18),
                  label: const Text('Videos & Player'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: widget.onOpenAudio ?? _triggerLibrary,
                  icon: const Icon(Icons.library_music_rounded, size: 18),
                  label: const Text('Audio & Tags'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => AiStudioScreen.open(
                    context,
                    initialAsset: MediaRepository().activeAsset,
                  ),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text('AI Enhancement'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => VoiceRecorderSheet.show(context),
                  icon: const Icon(Icons.mic_rounded, size: 18),
                  label: const Text('Voice Recorder'),
                ),
              ),
            ],
          ),

          // Active Jobs Card
          if (activeCount > 0) ...[
            const SizedBox(height: 14),
            Card(
              elevation: 0,
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.3)),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _triggerQueue,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.bolt_rounded, color: theme.colorScheme.primary, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$activeCount Active Conversion Job(s)',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          ),
                          const Text('Open Queue ->', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                        ],
                      ),
                      if (runningJobs.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${runningJobs.first.requestedFileName} • ${runningJobs.first.status.label}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: runningJobs.first.progress.clamp(0.0, 1.0)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(height: 18),
          // Quick Extraction Presets
          Text('Quick Extraction Presets', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: _quickPresets.map((preset) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    avatar: const Icon(Icons.flash_on_rounded, size: 15),
                    label: Text(preset.label, style: const TextStyle(fontSize: 12)),
                    onPressed: () {
                      if (widget.onOpenPreset != null) {
                        widget.onOpenPreset!(preset);
                      } else {
                        _triggerConvert();
                      }
                    },
                  ),
                );
              }).toList(),
            ),
          ),

          const SizedBox(height: 18),
          // Supported Output Formats
          Text('Supported Output Formats', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: AudioFormat.values.map((fmt) {
              return ActionChip(
                label: Text(fmt.extension.toUpperCase(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                onPressed: () {
                  if (widget.onOpenFormat != null) {
                    widget.onOpenFormat!(fmt);
                  } else {
                    _triggerConvert();
                  }
                },
              );
            }).toList(),
          ),

          const SizedBox(height: 18),
          ListenableBuilder(
            listenable: MediaRepository(),
            builder: (context, _) {
              final recentAssets = MediaRepository().recentMedia.take(6).toList();
              if (recentAssets.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Recent Device & Imported Media', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                      TextButton(
                        onPressed: _triggerLibrary,
                        child: const Text('Browse All'),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 82,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: recentAssets.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (ctx, i) {
                        final asset = recentAssets[i];
                        return SizedBox(
                          width: 210,
                          child: Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () async {
                                await MediaRepository().setActiveAsset(asset);
                                if (!mounted) return;
                                if (asset.category == MediaCategory.video) {
                                  Navigator.of(context).push(
                                    AppTransitions.slideFadeRoute(
                                      VideoPlayerScreen(playlist: [asset]),
                                    ),
                                  );
                                } else {
                                  final ok = await AudioPlayerService().playAsset(asset);
                                  if (ok && mounted) {
                                    await AudioPlayerScreen.open(
                                      context,
                                      filePath: asset.executableInputRef,
                                      asset: asset,
                                    );
                                  }
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      clipBehavior: Clip.antiAlias,
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: (asset.thumbnailPath != null && File(asset.thumbnailPath!).existsSync())
                                          ? Image.file(File(asset.thumbnailPath!), fit: BoxFit.cover)
                                          : Icon(
                                              asset.isVideo ? Icons.movie_rounded : Icons.music_note_rounded,
                                              color: theme.colorScheme.onPrimaryContainer,
                                            ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            asset.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                          ),
                                          Text(
                                            '${asset.category == MediaCategory.video ? 'VIDEO' : 'AUDIO'} • ${asset.formattedDuration}',
                                            style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
              );
            },
          ),
          // Recent Conversions
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Recent Conversions',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              TextButton(
                onPressed: _triggerLibrary,
                child: const Text('View Library'),
              ),
            ],
          ),
          if (_recentJobs.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'No completed conversions yet. Pick a video or audio file to begin.',
                style: TextStyle(fontSize: 12),
              ),
            )
          else
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
              ),
              child: Column(
                children: _recentJobs.map((job) {
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Text(
                        job.format.extension.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    title: Text(
                      job.requestedFileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${job.processingMethod} • ${job.outputSizeBytes > 0 ? '${(job.outputSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB' : ''}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.play_arrow_rounded),
                      onPressed: () => _playRecent(job),
                    ),
                    onTap: () => _playRecent(job),
                  );
                }).toList(),
              ),
            ),

          const SizedBox(height: 18),
          // Real Storage Information
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.storage_rounded, color: theme.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Storage Status', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          _deviceStorage == null || _folderStorage == null
                              ? 'Reading storage capacity...'
                              : '${_deviceStorage!.availableFormatted} free • '
                                  'V2A Library: ${_folderStorage!.sizeFormatted} '
                                  '(${_folderStorage!.fileCount} files)',
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),
          Center(
            child: Text(
              'V2A v${AppInfo.fullVersion} • ${AppInfo.edition}',
              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );

    if (widget.embeddedInShell) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('V2A Studio'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_rounded),
            onPressed: _triggerSettings,
          ),
        ],
      ),
      body: body,
    );
  }
}

class _StudioHeroActionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color onColor;
  final VoidCallback onTap;

  const _StudioHeroActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: onColor, size: 28),
              const SizedBox(height: 12),
              Text(
                title,
                style: TextStyle(color: onColor, fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(color: onColor.withValues(alpha: 0.85), fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
