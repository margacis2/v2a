import 'package:flutter/material.dart';
import 'studio_editor_tab.dart';

class StandaloneTrimmerScreen extends StatelessWidget {
  final String? initialAudioPath;

  const StandaloneTrimmerScreen({super.key, this.initialAudioPath});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Waveform Audio Editor')),
      body: StudioEditorTab(initialFilePath: initialAudioPath),
    );
  }
}
