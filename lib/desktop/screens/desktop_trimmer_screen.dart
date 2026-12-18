import 'package:flutter/material.dart';
import '../../screens/studio_editor_tab.dart';
import '../../screens/studio_tags_tab.dart';

class DesktopTrimmerScreen extends StatefulWidget {
  final String? initialFilePath;

  const DesktopTrimmerScreen({super.key, this.initialFilePath});

  @override
  State<DesktopTrimmerScreen> createState() => _DesktopTrimmerScreenState();
}

class _DesktopTrimmerScreenState extends State<DesktopTrimmerScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF13151B) : const Color(0xFFF8FAFC),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Desktop Audio Editor & Tag Studio',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, icon: Icon(Icons.graphic_eq_rounded, size: 16), label: Text('Waveform Editor')),
                    ButtonSegment(value: 1, icon: Icon(Icons.sell_outlined, size: 16), label: Text('Lossless Tags')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  StudioEditorTab(initialFilePath: widget.initialFilePath),
                  StudioTagsTab(initialFilePath: widget.initialFilePath),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
