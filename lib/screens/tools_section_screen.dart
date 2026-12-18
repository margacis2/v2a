import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/conversion_config.dart';
import '../services/job_queue_service.dart';
import 'active_jobs_screen.dart';
import 'studio_convert_tab.dart';
import 'studio_screen.dart';

enum ToolsSubMode { convert, queue }

/// Unified Tools workspace covering Video-to-Audio, Audio Processing,
/// Format Conversion, Trimmer shortcut, and Batch Conversion Queue.
class ToolsSectionScreen extends StatefulWidget {
  final ValueChanged<String?>? onOpenTrimmer;
  final VoidCallback? onOpenMetadata;

  const ToolsSectionScreen({
    super.key,
    this.onOpenTrimmer,
    this.onOpenMetadata,
  });

  @override
  State<ToolsSectionScreen> createState() => ToolsSectionScreenState();
}

class ToolsSectionScreenState extends State<ToolsSectionScreen> {
  ToolsSubMode _mode = ToolsSubMode.convert;
  StudioLaunchRequest? _request;

  void openConvertRequest(StudioLaunchRequest req) {
    setState(() {
      _mode = ToolsSubMode.convert;
      _request = req;
    });
  }

  void openQueue() {
    setState(() => _mode = ToolsSubMode.queue);
  }

  bool handleBack() {
    if (_mode == ToolsSubMode.queue) {
      setState(() => _mode = ToolsSubMode.convert);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final queue = Provider.of<JobQueueService>(context);
    final activeCount = queue.activeJobCount;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<ToolsSubMode>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(
                      value: ToolsSubMode.convert,
                      icon: Icon(Icons.tune_rounded, size: 17),
                      label: Text('Convert & Process', style: TextStyle(fontSize: 12)),
                    ),
                    ButtonSegment(
                      value: ToolsSubMode.queue,
                      icon: const Icon(Icons.playlist_play_rounded, size: 17),
                      label: Text(
                        activeCount > 0 ? 'Batch Queue ($activeCount)' : 'Batch Queue',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (sel) => setState(() => _mode = sel.first),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            children: [
              ActionChip(
                avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                label: const Text('Video-to-Audio', style: TextStyle(fontSize: 11)),
                onPressed: () => openConvertRequest(
                  StudioLaunchRequest(
                    requestId: DateTime.now().microsecondsSinceEpoch,
                    mode: StudioSubMode.convert,
                    preset: ConversionPreset.fastestCompatible,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ActionChip(
                avatar: const Icon(Icons.content_cut_rounded, size: 15),
                label: const Text('Audio Trimmer', style: TextStyle(fontSize: 11)),
                onPressed: () => widget.onOpenTrimmer?.call(null),
              ),
              const SizedBox(width: 8),
              ActionChip(
                avatar: const Icon(Icons.equalizer_rounded, size: 15),
                label: const Text('Format & EQ Convert', style: TextStyle(fontSize: 11)),
                onPressed: () => openConvertRequest(
                  StudioLaunchRequest(
                    requestId: DateTime.now().microsecondsSinceEpoch,
                    mode: StudioSubMode.convert,
                    format: AudioFormat.flac,
                  ),
                ),
              ),
              if (widget.onOpenMetadata != null) ...[
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.sell_outlined, size: 15),
                  label: const Text('Tag Editor', style: TextStyle(fontSize: 11)),
                  onPressed: widget.onOpenMetadata,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: IndexedStack(
            index: _mode.index,
            children: [
              StudioConvertTab(
                launchRequest: _request,
                onJobsEnqueued: openQueue,
                onOpenInEditor: (path) => widget.onOpenTrimmer?.call(path),
              ),
              const ActiveJobsScreen(embeddedInShell: true),
            ],
          ),
        ),
      ],
    );
  }
}
