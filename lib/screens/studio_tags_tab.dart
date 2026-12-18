import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import '../services/conversion_engine.dart';
import '../services/media_metadata_service.dart';
import '../services/media_repository.dart';
import '../services/output_manager.dart';
import '../widgets/permission_gate_card.dart';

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
  MediaAsset? _selectedAsset;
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
  String? _lastSyncedAssetId;
  bool _suppressRepoSync = false;
  late final VoidCallback _repoListener;

  @override
  void initState() {
    super.initState();
    _lastRequestId = widget.requestId;
    _repoListener = _onRepoChanged;
    MediaRepository().addListener(_repoListener);
    if (widget.initialFilePath != null) {
      _loadAudioFile(widget.initialFilePath!);
    } else if (MediaRepository().activeAsset != null) {
      _loadMediaAsset(MediaRepository().activeAsset!);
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
    MediaRepository().removeListener(_repoListener);
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _genreController.dispose();
    _yearController.dispose();
    _trackController.dispose();
    _outputNameController.dispose();
    super.dispose();
  }

  void _onRepoChanged() {
    if (!mounted || _suppressRepoSync) return;
    final active = MediaRepository().activeAsset;
    if (active != null && active.id != _lastSyncedAssetId) {
      _loadMediaAsset(active);
    }
  }

  Future<void> _pickAudioFile() async {
    if (!kIsWeb && Platform.isAndroid) {
      final imported = await MediaRepository().importViaSaf(allowMultiple: false);
      if (imported.isNotEmpty) {
        await _loadMediaAsset(imported.first);
      }
      return;
    }
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'mp3', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'wav', 'aiff',
        'mp4', 'mkv', 'mov', 'webm',
      ],
    );
    if (picked?.path != null) {
      await _loadAudioFile(picked!.path!);
    }
  }

  Future<void> _loadMediaAsset(MediaAsset asset) async {
    _lastSyncedAssetId = asset.id;
    await _loadAudioFile(asset.executableInputRef, knownAsset: asset);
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

  Future<void> _loadAudioFile(String filePath, {MediaAsset? knownAsset}) async {
    setState(() {
      _isInspecting = true;
      _statusMessage = null;
      _artworkPath = null;
    });

    final repo = MediaRepository();
    var asset = knownAsset ??
        await repo.importUriOrPath(
          contentUri: filePath,
          filePath: filePath.startsWith('content://') ? null : filePath,
          analyzeNow: true,
        );
    if (asset != null && !asset.isAnalyzed) {
      asset = await repo.analyzeAsset(asset);
    }

    final media = asset != null
        ? asset.toMediaFile()
        : await MediaMetadataService().analyzeMediaFile(filePath);
    if (!mounted) return;

    if (asset != null) {
      _lastSyncedAssetId = asset.id;
      _suppressRepoSync = true;
      try {
        await repo.setActiveAsset(asset);
      } finally {
        _suppressRepoSync = false;
      }
    }

    final displayName = asset?.displayName ?? media.fileName;
    final tags = media.embeddedTags;
    _titleController.text = tags?.title ?? p.basenameWithoutExtension(displayName);
    _artistController.text = tags?.artist ?? '';
    _albumController.text = tags?.album ?? '';
    _genreController.text = tags?.genre ?? '';
    _yearController.text = tags?.year ?? '';
    _trackController.text = tags?.trackNumber ?? '';
    _outputNameController.text = '${p.basenameWithoutExtension(displayName)}_tagged';

    final existingArt = asset?.artworkPath ??
        tags?.artworkPath ??
        await MediaMetadataService().extractEmbeddedArtworkToTemp(media.path);
    if (!mounted) return;

    setState(() {
      _selectedMedia = media;
      _selectedAsset = asset;
      _artworkPath = existingArt;
      _isInspecting = false;
    });
  }

  AudioFormat _inferFormat(String pathOrName) {
    final ext = p.extension(pathOrName).toLowerCase().replaceAll('.', '');
    return AudioFormat.values.firstWhere(
      (f) => f.extension == ext,
      orElse: () => AudioFormat.m4a,
    );
  }

  Future<void> _saveMetadata() async {
    final media = _selectedMedia;
    if (media == null) return;

    if (_replaceOriginal) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Overwrite Original File?'),
          content: Text(
            'This will replace "${_selectedAsset?.displayName ?? media.fileName}" in place only after FFprobe validates the new file. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Overwrite'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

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
      final repo = MediaRepository();
      if (_replaceOriginal && _selectedAsset != null) {
        await repo.analyzeAsset(_selectedAsset!, force: true);
        await _loadMediaAsset(_selectedAsset!);
      } else {
        final savedAsset = await repo.registerGeneratedOutput(res.outputPath);
        if (savedAsset != null) {
          await _loadMediaAsset(savedAsset);
        } else {
          await _loadAudioFile(res.outputPath);
        }
      }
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
    final displayName = _selectedAsset?.displayName ?? media?.fileName ?? '';
    final format = media != null ? _inferFormat(displayName.isNotEmpty ? displayName : media.path) : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        ListenableBuilder(
          listenable: MediaRepository(),
          builder: (context, _) {
            final repo = MediaRepository();
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SharedAssetPickerStrip(
                repo: repo,
                selectedAssetId: _selectedAsset?.id,
                onSelectAsset: (asset) async {
                  await repo.setActiveAsset(asset);
                  await _loadMediaAsset(asset);
                },
                onImportNewSaf: _isInspecting || _isSaving ? null : _pickAudioFile,
              ),
            );
          },
        ),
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
                  label: Text(media == null ? 'Select Media File (SAF)' : 'Change File ($displayName)'),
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
