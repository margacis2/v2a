import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../core/design_tokens.dart';
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../services/audio_player_service.dart';
import '../services/database_service.dart';
import '../services/job_queue_service.dart';
import '../services/update_service.dart';
import '../utils/app_transitions.dart';
import '../widgets/update_dialog.dart';
import '../widgets/v2a_logo_widget.dart';
import 'active_jobs_screen.dart';
import 'audio_player_screen.dart';
import 'file_picker_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';
import 'standalone_trimmer_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final DatabaseService _db = DatabaseService();
  List<ConversionJob> _recentConversions = [];
  bool _isLoadingRecents = true;

  @override
  void initState() {
    super.initState();
    _loadRecents();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoCheckUpdate());
  }

  Future<void> _maybeAutoCheckUpdate() async {
    if (!await UpdateService.shouldAutoCheckNow()) return;
    final result = await UpdateService.checkForUpdates();
    if (!mounted) return;
    if (result.error == null && result.hasUpdate) {
      await UpdateDialog.show(context, result);
    }
  }

  Future<void> _loadRecents() async {
    if (mounted) setState(() => _isLoadingRecents = true);
    final history = await _db.getHistory();
    if (!mounted) return;
    setState(() {
      _recentConversions = history.take(5).toList();
      _isLoadingRecents = false;
    });
  }

  void _openFilePicker({required bool isBatch}) {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push(
          AppTransitions.slideFadeRoute(
            FilePickerScreen(isBatchMode: isBatch),
          ),
        )
        .then((_) => _loadRecents());
  }

  void _openTrimmer() {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push(AppTransitions.slideFadeRoute(const StandaloneTrimmerScreen()))
        .then((_) => _loadRecents());
  }

  void _openPresetsSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet<ConversionPreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(
            V2ADesignTokens.s16,
            V2ADesignTokens.s4,
            V2ADesignTokens.s16,
            V2ADesignTokens.s24,
          ),
          children: [
            Text(
              'Choose a preset',
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: V2ADesignTokens.s8),
            ...ConversionPreset.values
                .where((p) => p != ConversionPreset.custom)
                .map(
                  (preset) => ListTile(
                    leading: const Icon(Icons.bolt_rounded),
                    title: Text(preset.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(preset.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.of(ctx).pop(preset),
                  ),
                ),
          ],
        ),
      ),
    ).then((preset) {
      if (preset != null && mounted) {
        _openFilePicker(isBatch: false);
      }
    });
  }

  Future<void> _playAudio(ConversionJob job) async {
    final file = File(job.finalOutputPath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Audio file no longer exists.')),
        );
      }
      return;
    }

    final ok = await AudioPlayerService().playSingleFile(job.finalOutputPath);
    if (ok && mounted) {
      await Navigator.of(context).push(
        AppTransitions.slideFadeRoute(
          AudioPlayerScreen(filePath: job.finalOutputPath),
        ),
      );
    }
  }

  Future<void> _shareAudio(ConversionJob job) async {
    final file = File(job.finalOutputPath);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Audio file no longer exists.')),
        );
      }
      return;
    }
    await SharePlus.instance.share(
      ShareParams(files: [XFile(job.finalOutputPath)], text: job.requestedFileName),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const V2ALogo(size: 30, showText: true),
        actions: [
          Selector<JobQueueService, int>(
            selector: (_, q) => q.activeJobCount,
            builder: (context, activeCount, _) => IconButton(
              icon: Badge(
                isLabelVisible: activeCount > 0,
                label: Text('$activeCount'),
                child: const Icon(Icons.playlist_play_rounded),
              ),
              tooltip: 'Queue',
              onPressed: () {
                Navigator.of(context)
                    .push(AppTransitions.slideFadeRoute(const ActiveJobsScreen()))
                    .then((_) => _loadRecents());
              },
            ),
          ),
          IconButton(
            icon: const Icon(Icons.history_rounded),
            tooltip: 'History',
            onPressed: () {
              Navigator.of(context)
                  .push(AppTransitions.slideFadeRoute(const HistoryScreen()))
                  .then((_) => _loadRecents());
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () {
              Navigator.of(context)
                  .push(AppTransitions.slideFadeRoute(const SettingsScreen()));
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadRecents,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(V2ADesignTokens.s16),
          children: [
            // Active conversion banner (only rebuilds when queue state changes)
            Selector<JobQueueService, ConversionJob?>(
              selector: (_, q) => q.isProcessing ? q.activeJob : null,
              builder: (context, activeJob, _) {
                if (activeJob == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: V2ADesignTokens.s16),
                  child: Card(
                    color: colors.primaryContainer,
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(V2ADesignTokens.radiusMd),
                      ),
                      leading: const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      title: Text(
                        activeJob.requestedFileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${(activeJob.progress * 100).toStringAsFixed(0)}% • ${activeJob.speedRatio.toStringAsFixed(1)}x',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          AppTransitions.slideFadeRoute(const ActiveJobsScreen()),
                        );
                      },
                    ),
                  ),
                );
              },
            ),

            // Single obvious primary action
            Semantics(
              button: true,
              label: 'Choose video to convert to audio',
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(V2ADesignTokens.radiusMd),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => _openFilePicker(isBatch: false),
                icon: const Icon(Icons.video_library_rounded, size: 24),
                label: const Text('Choose video', maxLines: 1),
              ),
            ),

            const SizedBox(height: V2ADesignTokens.s12),

            // Secondary row: Batch, Trimmer, Presets (single-line labels)
            Row(
              children: [
                Expanded(
                  child: _SecondaryActionTile(
                    icon: Icons.layers_rounded,
                    label: 'Batch',
                    onTap: () => _openFilePicker(isBatch: true),
                  ),
                ),
                const SizedBox(width: V2ADesignTokens.s8),
                Expanded(
                  child: _SecondaryActionTile(
                    icon: Icons.content_cut_rounded,
                    label: 'Trimmer',
                    onTap: _openTrimmer,
                  ),
                ),
                const SizedBox(width: V2ADesignTokens.s8),
                Expanded(
                  child: _SecondaryActionTile(
                    icon: Icons.tune_rounded,
                    label: 'Presets',
                    onTap: _openPresetsSheet,
                  ),
                ),
              ],
            ),

            const SizedBox(height: V2ADesignTokens.s24),

            // Recent conversions header
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent conversions',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context)
                        .push(AppTransitions.slideFadeRoute(const HistoryScreen()))
                        .then((_) => _loadRecents());
                  },
                  child: const Text('See all'),
                ),
              ],
            ),

            const SizedBox(height: V2ADesignTokens.s4),

            if (_isLoadingRecents)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: V2ADesignTokens.s24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_recentConversions.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(V2ADesignTokens.s24),
                  child: Column(
                    children: [
                      Icon(
                        Icons.audiotrack_rounded,
                        size: 36,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(height: V2ADesignTokens.s8),
                      Text(
                        'Your converted audio files will show up here.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              ..._recentConversions.map(
                (job) => Card(
                  margin: const EdgeInsets.only(bottom: V2ADesignTokens.s8),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: V2ADesignTokens.s12,
                      vertical: V2ADesignTokens.s4,
                    ),
                    title: Text(
                      job.requestedFileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: V2ADesignTokens.s4),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: V2ADesignTokens.s8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.secondaryContainer,
                              borderRadius: BorderRadius.circular(V2ADesignTokens.radiusSm),
                            ),
                            child: Text(
                              job.format.extension.toUpperCase(),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: colors.onSecondaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: V2ADesignTokens.s8),
                          Flexible(
                            child: Text(
                              job.formattedOutputSize,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Play',
                          constraints: const BoxConstraints(
                            minWidth: V2ADesignTokens.minTouchTarget,
                            minHeight: V2ADesignTokens.minTouchTarget,
                          ),
                          icon: Icon(Icons.play_circle_fill_rounded, color: colors.primary),
                          onPressed: () => _playAudio(job),
                        ),
                        IconButton(
                          tooltip: 'Share',
                          constraints: const BoxConstraints(
                            minWidth: V2ADesignTokens.minTouchTarget,
                            minHeight: V2ADesignTokens.minTouchTarget,
                          ),
                          icon: const Icon(Icons.share_outlined, size: 20),
                          onPressed: () => _shareAudio(job),
                        ),
                      ],
                    ),
                    onTap: () => _playAudio(job),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SecondaryActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(V2ADesignTokens.radiusMd),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: V2ADesignTokens.minTouchTarget + 16),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: V2ADesignTokens.s8,
              vertical: V2ADesignTokens.s12,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: colors.primary, size: 22),
                const SizedBox(height: V2ADesignTokens.s4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
