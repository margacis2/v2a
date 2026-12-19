import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../services/job_queue_service.dart';
import '../services/storage_service.dart';

/// Compact, real-time collapsible device resource telemetry widget displaying
/// genuine RAM, app memory, CPU (when measurable), storage, battery, thermal status,
/// active conversion jobs, and adaptive resource profile.
class DeviceResourcePanel extends StatefulWidget {
  final bool compact;
  final String engineLabel;

  const DeviceResourcePanel({
    super.key,
    this.compact = false,
    this.engineLabel = 'FFmpeg + Native',
  });

  @override
  State<DeviceResourcePanel> createState() => _DeviceResourcePanelState();
}

class _DeviceResourcePanelState extends State<DeviceResourcePanel> {
  DeviceResourceSnapshot? _snapshot;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    final snap = await StorageService().getDeviceResourceSnapshot();
    if (mounted) {
      setState(() => _snapshot = snap);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppStateProvider?>(context);
    if (appState != null && !appState.showResourceMonitor) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: () => appState.setShowResourceMonitor(true),
          icon: const Icon(Icons.memory_rounded, size: 15),
          label: const Text('Show Resource Monitor', style: TextStyle(fontSize: 11)),
        ),
      );
    }

    final theme = Theme.of(context);
    final queue = Provider.of<JobQueueService?>(context);
    final activeJobs = queue?.activeJobCount ?? 0;
    final snap = _snapshot;

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: Padding(
        padding: EdgeInsets.all(widget.compact ? 10 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.memory_rounded, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    snap == null
                        ? 'Reading device resources...'
                        : 'RAM: ${snap.ramSummary} • App: ${snap.appMemoryFormatted}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                if (appState != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    tooltip: 'Hide Resource Monitor',
                    icon: const Icon(Icons.visibility_off_outlined, size: 16),
                    onPressed: () => appState.setShowResourceMonitor(false),
                  ),
              ],
            ),
            if (snap != null) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: snap.ramUsageFraction,
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (snap.cpuUsagePercent != null)
                    _chip(theme, Icons.speed_rounded, 'CPU: ${snap.cpuUsagePercent!.toStringAsFixed(0)}% (${snap.cpuArch})')
                  else
                    _chip(theme, Icons.developer_board_rounded, '${snap.cpuCores} cores • ${snap.cpuArch}'),
                  _chip(theme, Icons.thermostat_rounded, 'Thermal: ${snap.thermalStatus}'),
                  _chip(theme, Icons.storage_rounded, 'Free: ${snap.availableStorageFormatted}'),
                  if (snap.batteryLevel != null)
                    _chip(
                      theme,
                      Icons.battery_std_rounded,
                      snap.batteryTempC != null
                          ? 'Battery: ${snap.batteryLevel}% (${snap.batteryTempC!.toStringAsFixed(1)}°C)'
                          : 'Battery: ${snap.batteryLevel}%',
                    ),
                  _chip(
                    theme,
                    Icons.bolt_rounded,
                    activeJobs > 0 ? '$activeJobs active • ${widget.engineLabel}' : widget.engineLabel,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chip(ThemeData theme, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
