import 'package:flutter/material.dart';
import 'library_screen.dart';
import 'studio_editor_tab.dart';
import 'studio_tags_tab.dart';

enum AudioSectionSubMode { library, editor, metadata }

/// Dedicated Audio section unifying Audio Library, Waveform Editor, and Lossless Metadata Editor.
class AudioSectionScreen extends StatefulWidget {
  final ValueChanged<String>? onConvertInStudio;

  const AudioSectionScreen({
    super.key,
    this.onConvertInStudio,
  });

  @override
  State<AudioSectionScreen> createState() => AudioSectionScreenState();
}

class AudioSectionScreenState extends State<AudioSectionScreen> {
  final GlobalKey<LibraryScreenState> _libraryKey =
      GlobalKey<LibraryScreenState>();

  AudioSectionSubMode _mode = AudioSectionSubMode.library;
  String? _editorPath;
  int _editorReqId = 0;
  String? _tagsPath;
  int _tagsReqId = 0;

  void openMode(AudioSectionSubMode mode, {String? filePath}) {
    setState(() {
      _mode = mode;
      if (mode == AudioSectionSubMode.editor && filePath != null) {
        _editorPath = filePath;
        _editorReqId++;
      } else if (mode == AudioSectionSubMode.metadata && filePath != null) {
        _tagsPath = filePath;
        _tagsReqId++;
      }
    });
  }

  bool handleBack() {
    if (_mode != AudioSectionSubMode.library) {
      setState(() => _mode = AudioSectionSubMode.library);
      return true;
    }
    return _libraryKey.currentState?.handleBack() ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SegmentedButton<AudioSectionSubMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: AudioSectionSubMode.library,
                icon: Icon(Icons.library_music_rounded, size: 17),
                label: Text('Audio', style: TextStyle(fontSize: 12)),
              ),
              ButtonSegment(
                value: AudioSectionSubMode.editor,
                icon: Icon(Icons.graphic_eq_rounded, size: 17),
                label: Text('Editor', style: TextStyle(fontSize: 12)),
              ),
              ButtonSegment(
                value: AudioSectionSubMode.metadata,
                icon: Icon(Icons.sell_rounded, size: 17),
                label: Text('Metadata', style: TextStyle(fontSize: 12)),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (sel) => setState(() => _mode = sel.first),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _mode.index,
            children: [
              LibraryScreen(
                key: _libraryKey,
                embeddedInShell: true,
                onEditAudioInStudio: (path) =>
                    openMode(AudioSectionSubMode.editor, filePath: path),
                onEditTagsInStudio: (path) =>
                    openMode(AudioSectionSubMode.metadata, filePath: path),
                onConvertInStudio: widget.onConvertInStudio,
              ),
              StudioEditorTab(
                initialFilePath: _editorPath,
                requestId: _editorReqId,
                onExportCompleted: () =>
                    setState(() => _mode = AudioSectionSubMode.library),
              ),
              StudioTagsTab(
                initialFilePath: _tagsPath,
                requestId: _tagsReqId,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
