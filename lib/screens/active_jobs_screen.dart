import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/conversion_job.dart';
import '../services/audio_player_service.dart';
import '../services/job_queue_service.dart';
import '../services/storage_service.dart';
import '../utils/app_transitions.dart';
import 'audio_player_screen.dart';
import 'result_screen.dart';

class ActiveJobsScreen extends StatefulWidget {
  final bool embeddedInShell;

  const ActiveJobsScreen({super.key, this.embeddedInShell = false});

  @override
  State<ActiveJobsScreen> createState() => _ActiveJobsScreenState();
}

class _ActiveJobsScreenState extends State<ActiveJobsScreen> {
  bool _multiSelect = false;
  final Set<String> _selectedIds = {};
  String _thermalStatus = 'Nominal';

  @override
  void initState() {
    super.initState();
    _loadThermal();
  }

  Future<void> _loadThermal() async {
    final t = await StorageService().getThermalStatus();
    if (mounted) setState(() => _thermalStatus = t);
  }

  Color _statusColor(ThemeData theme, JobStatus status) {
    switch (status) {
      case JobStatus.completed:
        return Colors.green;
      case JobStatus.failed:
      case JobStatus.waitingForStorage:
        return theme.colorScheme.error;
      case JobStatus.cancelled:
      case JobStatus.interrupted:
        return Colors.orange;
      case JobStatus.paused:
        return Colors.amber.shade700;
      case JobStatus.queued:
        return theme.colorScheme.onSurfaceVariant;
      case JobStatus.validating:
      case JobStatus.inspecting:
      case JobStatus.preparing:
      case JobStatus.running:
      case JobStatus.finalizing:
      case JobStatus.cancelling:
        return theme.colorScheme.primary;
    }
  }

  String _formatEta(int etaSeconds) {
    if (etaSeconds <= 0) {
      return '--';
    }
    final s = etaSeconds;
    if (s < 60) return '${s}s';
    final m = s ~/ 60;
    final rem = s % 60;
    if (m < 60) return '${m}m ${rem}s';
    final h = m ~/ 60;
    return '${h}h ${m % 60}m';
  }

  void _showDiagnostics(ConversionJob job) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Job Diagnostics — ${job.requestedFileName}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text('Lifecycle Stage: ${job.status.label}', style: const TextStyle(fontSize: 12)),
            Text('Processing Method: ${job.processingMethod}', style: const TextStyle(fontSize: 12)),
            Text('Target Format: ${job.format.label} (${job.bitrateKbps} kbps)', style: const TextStyle(fontSize: 12)),
            if (job.errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.errorContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  job.errorMessage!,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            if (job.diagnosticLog != null && job.diagnosticLog!.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('Engine / FFprobe Log:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    job.diagnosticLog!,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _playCompletedJob(ConversionJob job) async {
    if (job.finalOutputPath.isEmpty || !await File(job.finalOutputPath).exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Output file not found on disk.')),
        );
      }
      return;
    }
    final ok = await AudioPlayerService().playSingleFile(job.finalOutputPath);
    if (ok && mounted) {
      Navigator.of(context).push(
        AppTransitions.slideFadeRoute(AudioPlayerScreen(filePath: job.finalOutputPath)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final queue = Provider.of<JobQueueService>(context);
    final jobs = queue.jobs;
    final hasActive = queue.activeJobCount > 0;
    final hasFailedOrInterrupted = jobs.any(
      (j) =>
          j.status == JobStatus.failed ||
          j.status == JobStatus.interrupted ||
          j.status == JobStatus.waitingForStorage,
    );
    final hasFinished = jobs.any((j) => j.status.isFinished);

    final content = Column(
      children: [
        // Queue Summary & Bounded Concurrency Bar
        Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hasActive
                          ? '${queue.activeJobCount} active • Batch ${(queue.batchProgress * 100).round()}%'
                          : '${jobs.length} job(s) in queue',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                  Text(
                    'Thermal: $_thermalStatus',
                    style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // Concurrency selector
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 1, label: Text('1x', style: TextStyle(fontSize: 11))),
                        ButtonSegment(value: 2, label: Text('2x', style: TextStyle(fontSize: 11))),
                        ButtonSegment(value: 3, label: Text('3x', style: TextStyle(fontSize: 11))),
                      ],
                      selected: {queue.maxConcurrency.clamp(1, 3)},
                      onSelectionChanged: (s) => queue.setMaxConcurrency(s.first),
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: Icon(
                        queue.isQueuePaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                        size: 16,
                      ),
                      label: Text(queue.isQueuePaused ? 'Resume Queue' : 'Pause Queue', style: const TextStyle(fontSize: 11)),
                      onPressed: queue.isQueuePaused ? queue.resumeQueue : queue.pauseQueue,
                    ),
                    if (hasActive) ...[
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: Icon(Icons.stop_circle_outlined, size: 16, color: theme.colorScheme.error),
                        label: const Text('Cancel All', style: TextStyle(fontSize: 11)),
                        onPressed: queue.cancelAllJobs,
                      ),
                    ],
                    if (hasFailedOrInterrupted) ...[
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Retry Failed', style: const TextStyle(fontSize: 11)),
                        onPressed: queue.retryAllFailed,
                      ),
                    ],
                    if (hasFinished) ...[
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(Icons.cleaning_services_outlined, size: 16),
                        label: const Text('Clear Done', style: TextStyle(fontSize: 11)),
                        onPressed: queue.clearCompleted,
                      ),
                    ],
                    if (jobs.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      FilterChip(
                        label: const Text('Select', style: TextStyle(fontSize: 11)),
                        selected: _multiSelect,
                        onSelected: (v) => setState(() {
                          _multiSelect = v;
                          _selectedIds.clear();
                        }),
                      ),
                    ],
                  ],
                ),
              ),
              if (_multiSelect && _selectedIds.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('${_selectedIds.length} selected', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final ids = _selectedIds.toList();
                        await queue.removeJobsBulk(ids);
                        if (mounted) {
                          setState(() {
                            _selectedIds.clear();
                            _multiSelect = false;
                          });
                        }
                      },
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Remove Selected'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        // Job List
        Expanded(
          child: jobs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.layers_clear_rounded, size: 48, color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(height: 10),
                        const Text('Conversion Queue Empty', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(
                          'Start conversions from the Studio tab. Bounded parallel workers and recovery persistence run automatically.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  itemCount: jobs.length,
                  itemBuilder: (ctx, index) {
                    final job = jobs[index];
                    final statusColor = _statusColor(theme, job.status);
                    final isRunningStage = job.status.isRunningStage;

                    return Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: _multiSelect
                            ? () {
                                setState(() {
                                  if (_selectedIds.contains(job.id)) {
                                    _selectedIds.remove(job.id);
                                  } else {
                                    _selectedIds.add(job.id);
                                  }
                                });
                              }
                            : (job.status == JobStatus.completed
                                ? () => Navigator.of(context).push(
                                      AppTransitions.slideFadeRoute(ResultScreen(job: job)),
                                    )
                                : null),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (_multiSelect)
                                    Checkbox(
                                      value: _selectedIds.contains(job.id),
                                      onChanged: (v) {
                                        setState(() {
                                          if (v == true) {
                                            _selectedIds.add(job.id);
                                          } else {
                                            _selectedIds.remove(job.id);
                                          }
                                        });
                                      },
                                    ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: statusColor.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      job.status.label.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: statusColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      job.requestedFileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                  ),
                                  Text(
                                    job.format.extension.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${job.processingMethod} • ${job.sourceFileName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                              ),
                              if (isRunningStage) ...[
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: job.status == JobStatus.running && job.progress > 0
                                      ? job.progress.clamp(0.0, 1.0)
                                      : null,
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      job.status == JobStatus.running
                                          ? '${(job.progress * 100).toStringAsFixed(1)}% '
                                              '${job.speedRatio > 0 ? '(${job.speedRatio.toStringAsFixed(1)}x)' : ''}'
                                          : '${job.status.label}...',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      'ETA: ${_formatEta(job.etaSeconds)}',
                                      style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ],
                              if (job.errorMessage != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  job.errorMessage!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: theme.colorScheme.error),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  if (job.status == JobStatus.queued || isRunningStage)
                                    TextButton.icon(
                                      onPressed: () => queue.cancelJob(job.id),
                                      icon: const Icon(Icons.close_rounded, size: 16),
                                      label: const Text('Cancel', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (job.status == JobStatus.queued)
                                    TextButton.icon(
                                      onPressed: () => queue.pauseJob(job.id),
                                      icon: const Icon(Icons.pause_rounded, size: 16),
                                      label: const Text('Pause', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (job.status == JobStatus.paused)
                                    TextButton.icon(
                                      onPressed: () => queue.resumeJob(job.id),
                                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                                      label: const Text('Resume', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (job.status == JobStatus.failed ||
                                      job.status == JobStatus.cancelled ||
                                      job.status == JobStatus.interrupted ||
                                      job.status == JobStatus.waitingForStorage)
                                    TextButton.icon(
                                      onPressed: () => queue.retryJob(job.id),
                                      icon: const Icon(Icons.refresh_rounded, size: 16),
                                      label: const Text('Retry', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (job.status == JobStatus.completed) ...[
                                    TextButton.icon(
                                      onPressed: () => _playCompletedJob(job),
                                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                                      label: const Text('Play', style: TextStyle(fontSize: 12)),
                                    ),
                                    TextButton.icon(
                                      onPressed: () {
                                        if (job.finalOutputPath.isNotEmpty) {
                                          SharePlus.instance.share(
                                            ShareParams(files: [XFile(job.finalOutputPath)]),
                                          );
                                        }
                                      },
                                      icon: const Icon(Icons.share_rounded, size: 16),
                                      label: const Text('Share', style: TextStyle(fontSize: 12)),
                                    ),
                                  ],
                                  if (job.errorMessage != null || job.diagnosticLog != null)
                                    TextButton.icon(
                                      onPressed: () => _showDiagnostics(job),
                                      icon: const Icon(Icons.bug_report_outlined, size: 16),
                                      label: const Text('Diagnostics', style: TextStyle(fontSize: 12)),
                                    ),
                                  if (!isRunningStage)
                                    TextButton.icon(
                                      onPressed: () => queue.removeJob(job.id),
                                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                                      label: const Text('Remove', style: TextStyle(fontSize: 12)),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );

    if (widget.embeddedInShell) {
      return content;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Conversion Queue')),
      body: content,
    );
  }
}
