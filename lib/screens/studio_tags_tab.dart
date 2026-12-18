import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_file.dart';
import '../services/conversion_engine.dart';
import '../services/media_metadata_service.dart';
import '../services/output_manager.dart';

/// Standalone lossless metadata & artwork editor using FFmpeg stream copy.
class StudioTagsTab extends StatefulWidget {
  final String? initialFilePath;
  final int? requestId;

  const StudioTagsTab({
    super.key,
    this.initialFilePath,
    this.requestId,
  });

  @override
  State<StudioTagsTab> createState() => _StudioTagsTabState();
}

class _StudioTagsTabState extends State<StudioTagsTab> {
  MediaFile? _selectedMedia;
  bool _isInspecting = false;
  bool _isSaving = false;
  bool _replaceOriginal = false;
  String? _artworkPath;
  String? _statusMessage;

  final _titleController = TextEditingController();
  final _artistController = TextEditingController();
  final _albumController = TextEditingController();
  final _genreController = TextEditingController();
  final _yearController = TextEditingController();
  final _trackController = TextEditingController();
  final _outputNameController = TextEditingController();

  int? _lastRequestId;

  @override
  void initState() {
    super.initState();
    _lastRequestId = widget.requestId;
    if (widget.initialFilePath != null) {
      _loadAudioFile(widget.initialFilePath!);
    }
  }

  @override
  void didUpdateWidget(covariant StudioTagsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFilePath != null &&
        widget.requestId != _lastRequestId) {
      _lastRequestId = widget.requestId;
      _loadAudioFile(widget.initialFilePath!);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _genreController.dispose();
    _yearController.dispose();
    _trackController.dispose();
    _outputNameController.dispose();
    super.dispose();
  }

  Future<void> _pickAudioFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'mp3', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'wav', 'aiff',
      ],
    );
    if (picked?.path != null) {
      await _loadAudioFile(picked!.path!);
    }
  }

  Future<void> _pickArtwork() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked?.path != null && mounted) {
      setState(() => _artworkPath = picked!.path);
    }
  }

  Future<void> _loadAudioFile(String filePath) async {
    setState(() {
      _isInspecting = true;
      _statusMessage = null;
      _artworkPath = null;
    });

    final media = await MediaMetadataService().analyzeMediaFile(filePath);
    if (!mounted) return;

    final tags = media.embeddedTags;
    _titleController.text = tags?.title ?? p.basenameWithoutExtension(filePath);
    _artistController.text = tags?.artist ?? '';
    _albumController.text = tags?.album ?? '';
    _genreController.text = tags?.genre ?? '';
    _yearController.text = tags?.year ?? '';
    _trackController.text = tags?.trackNumber ?? '';
    _outputNameController.text = '${p.basenameWithoutExtension(filePath)}_tagged';

    setState(() {
      _selectedMedia = media;
      _isInspecting = false;
    });
  }

  AudioFormat _inferFormat(String path) {
    final ext = p.extension(path).toLowerCase().replaceAll('.', '');
    return AudioFormat.values.firstWhere(
      (f) => f.extension == ext,
      orElse: () => AudioFormat.mp3,
    );
  }

  Future<void> _saveMetadata() async {
    final media = _selectedMedia;
    if (media == null) return;

    setState(() {
      _isSaving = true;
      _statusMessage = 'Writing metadata via stream copy (zero re-encoding)...';
    });

    final tags = AudioMetadataTags(
      title: _titleController.text.trim(),
      artist: _artistController.text.trim(),
      album: _albumController.text.trim(),
      genre: _genreController.text.trim(),
      year: _yearController.text.trim(),
      trackNumber: _trackController.text.trim(),
      artworkPath: _artworkPath,
      preserveMetadata: true,
    );

    final outDir = await OutputManager().getActiveOutputDirectory();
    final res = await ConversionEngine().updateAudioMetadataLossless(
      sourcePath: media.path,
      metadata: tags,
      outputDirectory: outDir.path,
      outputBaseName: _outputNameController.text.trim().isEmpty
          ? null
          : _outputNameController.text.trim(),
      replaceOriginal: _replaceOriginal,
    );

    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (res.success) {
        _statusMessage = 'Saved cleanly to ${p.basename(res.outputPath)}';
      } else {
        _statusMessage = res.errorMessage ?? 'Failed to write metadata.';
      }
    });

    if (res.success) {
      await _loadAudioFile(res.outputPath);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Metadata saved to ${p.basename(res.outputPath)}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => OpenFilex.open(res.outputPath),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = _selectedMedia;
    final format = media != null ? _inferFormat(media.path) : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.sell_rounded, color: theme.colorScheme.primary),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Lossless Tag & Artwork Editor', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          Text(
                            'Updates ID3, Vorbis Comments & MP4 metadata without re-encoding audio.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: _isInspecting || _isSaving ? null : _pickAudioFile,
                  icon: const Icon(Icons.audio_file_rounded),
                  label: Text(media == null ? 'Select Audio File' : 'Change File (${media.fileName})'),
                ),
                if (media != null) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Chip(label: Text(format!.label)),
                      Chip(label: Text(media.formattedDuration)),
                      Chip(label: Text(media.formattedSize)),
                      if (media.primaryAudioTrack != null)
                        Chip(label: Text(media.primaryAudioTrack!.codec.toUpperCase())),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_isInspecting)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (media != null && !_isInspecting) ...[
          const SizedBox(height: 14),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _artistController,
                    decoration: const InputDecoration(labelText: 'Artist'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _albumController,
                    decoration: const InputDecoration(labelText: 'Album'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _genreController,
                          decoration: const InputDecoration(labelText: 'Genre'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          controller: _yearController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Year'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 84,
                        child: TextField(
                          controller: _trackController,
                          decoration: const InputDecoration(labelText: 'Track #'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (format != null && format.supportsArtwork)
                    Row(
                      children: [
                        if (_artworkPath != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(_artworkPath!),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                        if (_artworkPath != null) const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _pickArtwork,
                            icon: const Icon(Icons.image_outlined, size: 18),
                            label: Text(
                              _artworkPath == null ? 'Embed Album Artwork' : 'Change Artwork (${p.basename(_artworkPath!)})',
                            ),
                          ),
                        ),
                      ],
                    )
                  else if (format != null)
                    Text(
                      '${format.label} container does not support embedded image artwork; text tags will be updated.',
                      style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                    ),
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Replace original file in place', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      _replaceOriginal
                          ? 'Warning: overwrites original only after FFprobe validates the new file'
                          : 'Default: writes a separate tagged copy in V2A Audio folder',
                      style: const TextStyle(fontSize: 12),
                    ),
                    value: _replaceOriginal,
                    onChanged: (v) => setState(() => _replaceOriginal = v),
                  ),
                  if (!_replaceOriginal) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _outputNameController,
                      decoration: const InputDecoration(
                        labelText: 'Output File Name',
                        hintText: 'Tagged copy filename',
                      ),
                    ),
                  ],
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _isSaving ? null : _saveMetadata,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_rounded),
                    label: Text(_isSaving ? 'Updating Metadata...' : 'Save Metadata (Lossless)'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
