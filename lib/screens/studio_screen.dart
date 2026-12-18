import 'package:flutter/material.dart';
import '../models/conversion_config.dart';
import 'studio_convert_tab.dart';
import 'studio_editor_tab.dart';
import 'studio_tags_tab.dart';

enum StudioSubMode {
  convert('Convert', Icons.swap_horiz_rounded),
  editor('Editor', Icons.content_cut_rounded),
  tags('Metadata', Icons.sell_outlined);

  final String label;
  final IconData icon;
  const StudioSubMode(this.label, this.icon);
}

class StudioLaunchRequest {
  final int requestId;
  final StudioSubMode mode;
  final List<String> filePaths;
  final ConversionPreset? preset;
  final AudioFormat? format;

  const StudioLaunchRequest({
    required this.requestId,
    required this.mode,
    this.filePaths = const [],
    this.preset,
    this.format,
  });
}

class StudioScreen extends StatefulWidget {
  final StudioLaunchRequest? launchRequest;
  final VoidCallback? onJobsEnqueued;

  const StudioScreen({
    super.key,
    this.launchRequest,
    this.onJobsEnqueued,
  });

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  StudioSubMode _mode = StudioSubMode.convert;
  int? _lastRequestId;

  @override
  void initState() {
    super.initState();
    _consumeLaunchRequest(widget.launchRequest);
  }

  @override
  void didUpdateWidget(covariant StudioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.launchRequest != null &&
        widget.launchRequest!.requestId != _lastRequestId) {
      _consumeLaunchRequest(widget.launchRequest);
    }
  }

  void _consumeLaunchRequest(StudioLaunchRequest? req) {
    if (req == null) return;
    _lastRequestId = req.requestId;
    setState(() {
      _mode = req.mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.launchRequest;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: SegmentedButton<StudioSubMode>(
            showSelectedIcon: false,
            segments: StudioSubMode.values
                .map(
                  (m) => ButtonSegment<StudioSubMode>(
                    value: m,
                    icon: Icon(m.icon, size: 18),
                    label: Text(m.label),
                  ),
                )
                .toList(),
            selected: {_mode},
            onSelectionChanged: (sel) {
              if (sel.isNotEmpty) {
                setState(() => _mode = sel.first);
              }
            },
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _mode.index,
            children: [
              StudioConvertTab(
                launchRequest:
                    req != null && req.mode == StudioSubMode.convert ? req : null,
                onJobsEnqueued: widget.onJobsEnqueued,
                onOpenInEditor: (path) {
                  setState(() {
                    _mode = StudioSubMode.editor;
                  });
                },
              ),
              StudioEditorTab(
                initialFilePath: req != null &&
                        req.mode == StudioSubMode.editor &&
                        req.filePaths.isNotEmpty
                    ? req.filePaths.first
                    : null,
                requestId: req?.requestId,
                onExportCompleted: widget.onJobsEnqueued,
              ),
              StudioTagsTab(
                initialFilePath: req != null &&
                        req.mode == StudioSubMode.tags &&
                        req.filePaths.isNotEmpty
                    ? req.filePaths.first
                    : null,
                requestId: req?.requestId,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
