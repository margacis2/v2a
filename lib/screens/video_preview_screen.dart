import 'package:flutter/material.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import 'video_player_screen.dart';

/// Backward-compatible wrapper routing legacy `VideoPreviewScreen` callers
/// into the full-featured Media3 `VideoPlayerScreen`.
class VideoPreviewScreen extends StatelessWidget {
  final MediaFile mediaFile;

  const VideoPreviewScreen({
    super.key,
    required this.mediaFile,
  });

  @override
  Widget build(BuildContext context) {
    final asset = MediaAsset.fromMediaFile(mediaFile);
    return VideoPlayerScreen(
      playlist: [asset],
      initialIndex: 0,
    );
  }
}
