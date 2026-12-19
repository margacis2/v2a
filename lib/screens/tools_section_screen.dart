import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/job_queue_service.dart';
import 'active_jobs_screen.dart';
import 'studio_convert_tab.dart';
import 'studio_screen.dart';
import 'tools_catalogue_tab.dart';

enum ToolsSubMode { convert, queue, catalogue }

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
    if (_mode != ToolsSubMode.convert) {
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
                        activeCount > 0 ? 'Queue ($activeCount)' : 'Queue',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    const ButtonSegment(
                      value: ToolsSubMode.catalogue,
                      icon: Icon(Icons.apps_rounded, size: 17),
                      label: Text('Catalogue', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (sel) => setState(() => _mode = sel.first),
                ),
              ),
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
              ToolsCatalogueTab(
                onLaunchConvert: openConvertRequest,
                onOpenQueue: openQueue,
                onOpenTrimmer: widget.onOpenTrimmer,
                onOpenMetadata: widget.onOpenMetadata,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
