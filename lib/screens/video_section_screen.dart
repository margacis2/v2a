import 'package:flutter/material.dart';
import '../models/media_asset.dart';
import 'media_browser_screen.dart';
import 'studio_convert_tab.dart';
import 'studio_screen.dart';

enum VideoSectionMode { library, convert }

/// Dedicated Video section: Video Library + Video Player launcher + Video-to-Audio conversion.
class VideoSectionScreen extends StatefulWidget {
  final ValueChanged<MediaAsset>? onEditAudio;
  final ValueChanged<MediaAsset>? onEditMetadata;
  final VoidCallback? onJobsEnqueued;

  const VideoSectionScreen({
    super.key,
    this.onEditAudio,
    this.onEditMetadata,
    this.onJobsEnqueued,
  });

  @override
  State<VideoSectionScreen> createState() => VideoSectionScreenState();
}

class VideoSectionScreenState extends State<VideoSectionScreen> {
  final GlobalKey<MediaBrowserScreenState> _browserKey =
      GlobalKey<MediaBrowserScreenState>();

  VideoSectionMode _mode = VideoSectionMode.library;
  StudioLaunchRequest? _convertRequest;

  void openConvertForAssets(List<MediaAsset> assets) {
    setState(() {
      _mode = VideoSectionMode.convert;
      _convertRequest = StudioLaunchRequest(
        requestId: DateTime.now().microsecondsSinceEpoch,
        mode: StudioSubMode.convert,
        filePaths: assets.map((a) => a.executableInputRef).toList(),
      );
    });
  }

  bool handleBack() {
    if (_mode == VideoSectionMode.convert) {
      setState(() => _mode = VideoSectionMode.library);
      return true;
    }
    return _browserKey.currentState?.handleBack() ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SegmentedButton<VideoSectionMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: VideoSectionMode.library,
                icon: Icon(Icons.video_library_rounded, size: 17),
                label: Text('Videos & Player', style: TextStyle(fontSize: 12)),
              ),
              ButtonSegment(
                value: VideoSectionMode.convert,
                icon: Icon(Icons.audiotrack_rounded, size: 17),
                label: Text('Extract Audio', style: TextStyle(fontSize: 12)),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (sel) => setState(() => _mode = sel.first),
          ),
        ),
        Expanded(
          child: _mode == VideoSectionMode.library
              ? MediaBrowserScreen(
                  key: _browserKey,
                  lockedCategory: MediaCategory.video,
                  embeddedInShell: true,
                  onConvertAssets: openConvertForAssets,
                  onEditAudio: widget.onEditAudio,
                  onEditMetadata: widget.onEditMetadata,
                )
              : StudioConvertTab(
                  launchRequest: _convertRequest,
                  onJobsEnqueued: widget.onJobsEnqueued,
                  onOpenInEditor: (path) {
                    widget.onEditAudio?.call(
                      MediaAsset(
                        id: MediaAsset.computeCanonicalId(contentUri: path),
                        contentUri: path,
                        filePath: path.startsWith('content://') ? null : path,
                        originalFileName: path,
                        displayName: path,
                        mimeType: 'audio/*',
                        extension: '',
                        category: MediaCategory.audio,
                        durationMs: 0,
                        sizeBytes: 0,
                        importDate: DateTime.now(),
                        modifiedAt: DateTime.now(),
                        sourceLocation: MediaSourceLocation.filesystem,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
