import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/conversion_config.dart';
import '../services/media_repository.dart';
import 'ai_studio_screen.dart';
import 'studio_screen.dart';
import 'voice_recorder_sheet.dart';

enum ToolCategory {
  audioEditing('Audio Editing'),
  audioProcessing('Audio Processing'),
  aiEnhancement('AI Enhancement'),
  recording('Recording'),
  videoTools('Video Tools'),
  batchProcessing('Batch Processing'),
  fileManagement('File Management');

  final String label;
  const ToolCategory(this.label);
}

class _ToolEntry {
  final String id;
  final String title;
  final String description;
  final String ioSummary;
  final ToolCategory category;
  final IconData icon;
  final bool supported;
  final String? unsupportedReason;

  const _ToolEntry({
    required this.id,
    required this.title,
    required this.description,
    required this.ioSummary,
    required this.category,
    required this.icon,
    this.supported = true,
    this.unsupportedReason,
  });
}

class ToolsCatalogueTab extends StatefulWidget {
  final ValueChanged<StudioLaunchRequest> onLaunchConvert;
  final VoidCallback onOpenQueue;
  final ValueChanged<String?>? onOpenTrimmer;
  final VoidCallback? onOpenMetadata;

  const ToolsCatalogueTab({
    super.key,
    required this.onLaunchConvert,
    required this.onOpenQueue,
    this.onOpenTrimmer,
    this.onOpenMetadata,
  });

  @override
  State<ToolsCatalogueTab> createState() => _ToolsCatalogueTabState();
}

class _ToolsCatalogueTabState extends State<ToolsCatalogueTab> {
  static const _favKey = 'v2a_tool_favorites';
  static const _recentKey = 'v2a_tool_recent';

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  Set<String> _favorites = {};
  List<String> _recentIds = [];

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _favorites = (prefs.getStringList(_favKey) ?? const []).toSet();
        _recentIds = prefs.getStringList(_recentKey) ?? const [];
      });
    } catch (_) {}
  }

  Future<void> _toggleFavorite(String id) async {
    final next = Set<String>.from(_favorites);
    if (!next.remove(id)) next.add(id);
    setState(() => _favorites = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_favKey, next.toList());
    } catch (_) {}
  }

  Future<void> _recordRecent(String id) async {
    final next = [id, ..._recentIds.where((e) => e != id)].take(6).toList();
    setState(() => _recentIds = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentKey, next);
    } catch (_) {}
  }

  List<_ToolEntry> _buildEntries() {
    final isAndroid = !kIsWeb && Platform.isAndroid;
    return [
      const _ToolEntry(
        id: 'trim_split_merge',
        title: 'Trim, Split & Merge Audio',
        description: 'Millisecond waveform selection, multi-region export, fade in/out, and merge.',
        ioSummary: 'In: MP3, M4A, WAV, FLAC, Video → Out: Audio',
        category: ToolCategory.audioEditing,
        icon: Icons.content_cut_rounded,
      ),
      const _ToolEntry(
        id: 'metadata_editor',
        title: 'Lossless Metadata & Artwork Editor',
        description: 'Edit Title, Artist, Album, Year, Genre, Track, and cover art without re-encoding.',
        ioSummary: 'In: MP3, M4A, FLAC, OGG → Out: Same container',
        category: ToolCategory.audioEditing,
        icon: Icons.sell_outlined,
      ),
      const _ToolEntry(
        id: 'audio_converter',
        title: 'Format Converter & Smart Copy',
        description: 'Convert or stream-copy between MP3, AAC, M4A, WAV, FLAC, OGG, Opus, AIFF.',
        ioSummary: 'In: Video / Audio → Out: 8 formats',
        category: ToolCategory.audioProcessing,
        icon: Icons.swap_horiz_rounded,
      ),
      const _ToolEntry(
        id: 'eq_loudness',
        title: '10-Band EQ, Volume & Loudness',
        description: 'Adjust 10-band EQ, bass/treble gain, and EBU R128 loudness normalization.',
        ioSummary: 'In: Video / Audio → Out: Processed audio',
        category: ToolCategory.audioProcessing,
        icon: Icons.equalizer_rounded,
      ),
      const _ToolEntry(
        id: 'silence_trim',
        title: 'Silence Remover & Fade Effects',
        description: 'Automatically trim dead air and apply smooth fade-in / fade-out curves.',
        ioSummary: 'In: Video / Audio → Out: Trimmed audio',
        category: ToolCategory.audioProcessing,
        icon: Icons.graphic_eq_rounded,
      ),
      const _ToolEntry(
        id: 'ai_noise_removal',
        title: 'AI Noise Removal & Voice Studio',
        description: 'Offline fan/hiss/hum removal, Studio & Podcast voice styles, A/B preview.',
        ioSummary: 'In: Video / Audio → Out: M4A, MP3, WAV, FLAC',
        category: ToolCategory.aiEnhancement,
        icon: Icons.auto_fix_high_rounded,
      ),
      const _ToolEntry(
        id: 'ai_model_manager',
        title: 'AI Model Manager',
        description: 'Download, verify SHA-256, pause/resume, or delete offline speech models.',
        ioSummary: 'RNNoise (BSD-3) • DeepFilterNet3 • GTCRN',
        category: ToolCategory.aiEnhancement,
        icon: Icons.download_for_offline_outlined,
      ),
      _ToolEntry(
        id: 'voice_recorder',
        title: 'Voice & Audio Recorder',
        description: 'Record 48 kHz M4A/MP3/WAV with live meter, pause/resume, and mic noise suppression.',
        ioSummary: 'Mic → M4A, MP3, WAV (auto-indexed)',
        category: ToolCategory.recording,
        icon: Icons.mic_rounded,
        supported: isAndroid,
        unsupportedReason: isAndroid ? null : 'Android microphone API required',
      ),
      const _ToolEntry(
        id: 'video_to_audio',
        title: 'Video-to-Audio Extractor',
        description: 'Extract or stream-copy audio tracks from MP4, MKV, MOV, AVI, and WebM.',
        ioSummary: 'In: MP4/MKV/MOV/AVI/WebM → Out: Fast Copy / Encode',
        category: ToolCategory.videoTools,
        icon: Icons.movie_creation_outlined,
      ),
      const _ToolEntry(
        id: 'batch_queue',
        title: 'Batch Conversion Queue',
        description: 'Adaptive multi-job queue with RAM/thermal throttling, pause/resume, and retry.',
        ioSummary: 'Bounded Rust Scheduler (1–3 workers)',
        category: ToolCategory.batchProcessing,
        icon: Icons.playlist_play_rounded,
      ),
      const _ToolEntry(
        id: 'duplicate_cleanup',
        title: 'Library Duplicate & Storage Manager',
        description: 'Review duplicates, verify library health, and manage physical vs index deletions.',
        ioSummary: 'MediaRepository + SQLite v5',
        category: ToolCategory.fileManagement,
        icon: Icons.cleaning_services_outlined,
      ),
    ];
  }

  void _openTool(_ToolEntry tool) {
    if (!tool.supported) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tool.unsupportedReason ?? 'Not supported on this platform')),
      );
      return;
    }
    _recordRecent(tool.id);
    switch (tool.id) {
      case 'trim_split_merge':
        widget.onOpenTrimmer?.call(MediaRepository().activeAsset?.executableInputRef);
      case 'metadata_editor':
        widget.onOpenMetadata?.call();
      case 'audio_converter':
      case 'eq_loudness':
      case 'silence_trim':
        widget.onLaunchConvert(
          StudioLaunchRequest(
            requestId: DateTime.now().microsecondsSinceEpoch,
            mode: StudioSubMode.convert,
            format: AudioFormat.m4a,
          ),
        );
      case 'video_to_audio':
        widget.onLaunchConvert(
          StudioLaunchRequest(
            requestId: DateTime.now().microsecondsSinceEpoch,
            mode: StudioSubMode.convert,
            preset: ConversionPreset.fastestCompatible,
          ),
        );
      case 'ai_noise_removal':
      case 'ai_model_manager':
        AiStudioScreen.open(context, initialAsset: MediaRepository().activeAsset);
      case 'voice_recorder':
        VoiceRecorderSheet.show(context);
      case 'batch_queue':
      case 'duplicate_cleanup':
        widget.onOpenQueue();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = _buildEntries();
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? all
        : all
            .where((t) =>
                t.title.toLowerCase().contains(q) ||
                t.description.toLowerCase().contains(q) ||
                t.category.label.toLowerCase().contains(q))
            .toList();

    final favTools = filtered.where((t) => _favorites.contains(t.id)).toList();
    final recentTools = _recentIds
        .map((id) => filtered.where((t) => t.id == id).firstOrNull)
        .whereType<_ToolEntry>()
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
      children: [
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search tools (noise removal, trim, recorder, batch...)',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  )
                : null,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 12),
        if (favTools.isNotEmpty) ...[
          _sectionHeader(theme, 'Favorites'),
          ...favTools.map((t) => _toolCard(theme, t)),
          const SizedBox(height: 8),
        ],
        if (recentTools.isNotEmpty && q.isEmpty) ...[
          _sectionHeader(theme, 'Recently Used'),
          ...recentTools.map((t) => _toolCard(theme, t)),
          const SizedBox(height: 8),
        ],
        ...ToolCategory.values.map((cat) {
          final catTools = filtered.where((t) => t.category == cat).toList();
          if (catTools.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionHeader(theme, cat.label),
              ...catTools.map((t) => _toolCard(theme, t)),
              const SizedBox(height: 8),
            ],
          );
        }),
      ],
    );
  }

  Widget _sectionHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 4),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w800,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _toolCard(ThemeData theme, _ToolEntry tool) {
    final isFav = _favorites.contains(tool.id);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: ListTile(
        enabled: tool.supported,
        leading: CircleAvatar(
          backgroundColor: tool.supported
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHighest,
          child: Icon(
            tool.icon,
            size: 20,
            color: tool.supported
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
        title: Text(
          tool.title,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tool.description, style: const TextStyle(fontSize: 11.5)),
            const SizedBox(height: 2),
            Text(
              tool.supported ? tool.ioSummary : (tool.unsupportedReason ?? 'Unavailable'),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: tool.supported
                    ? theme.colorScheme.secondary
                    : theme.colorScheme.error,
              ),
            ),
          ],
        ),
        trailing: IconButton(
          icon: Icon(
            isFav ? Icons.star_rounded : Icons.star_border_rounded,
            color: isFav ? Colors.amber : theme.colorScheme.onSurfaceVariant,
            size: 20,
          ),
          onPressed: () => _toggleFavorite(tool.id),
        ),
        onTap: () => _openTool(tool),
      ),
    );
  }
}
