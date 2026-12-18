import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import '../models/conversion_config.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import '../services/audio_editor_controller.dart';
import '../services/audio_editor_export_service.dart';
import '../services/media_metadata_service.dart';
import '../services/media_repository.dart';
import '../services/output_manager.dart';
import '../services/waveform_service.dart';
import '../widgets/permission_gate_card.dart';
import '../widgets/waveform_editor_widget.dart';

/// Advanced audio editing workspace: real waveform, zoom, ms selection,
/// multi-region split/merge, fades, undo/redo, and export.
class StudioEditorTab extends StatefulWidget {
  final String? initialFilePath;
  final int? requestId;
  final VoidCallback? onExportCompleted;

  const StudioEditorTab({
    super.key,
    this.initialFilePath,
    this.requestId,
    this.onExportCompleted,
  });

  @override
  State<StudioEditorTab> createState() => _StudioEditorTabState();
}

class _StudioEditorTabState extends State<StudioEditorTab> {
  final AudioEditorController _editor = AudioEditorController();
  final AudioPlayer _previewPlayer = AudioPlayer();

  MediaFile? _sourceMedia;
  MediaAsset? _sourceAsset;
  WaveformExtractionResult? _waveform;
  bool _isLoadingMedia = false;
  bool _isLoadingWaveform = false;
  bool _isExporting = false;
  double _exportProgress = 0.0;
  String? _statusText;

  AudioFormat _exportFormat = AudioFormat.m4a;
  int _exportBitrate = 192;
  int _selectedTrackOrdinal = 0;
  int _playheadMs = 0;
  bool _isPlaying = false;
  int? _lastRequestId;
  String? _lastSyncedAssetId;
  bool _suppressRepoSync = false;
  late final VoidCallback _repoListener;

  final _startController = TextEditingController();
  final _endController = TextEditingController();
  final _exportNameController = TextEditingController();

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _playerStateSub;

  @override
  void initState() {
    super.initState();
    _lastRequestId = widget.requestId;
    _editor.addListener(_onEditorChanged);
    _repoListener = _onRepoChanged;
    MediaRepository().addListener(_repoListener);

    _posSub = _previewPlayer.positionStream.listen((pos) {
      if (!mounted) return;
      final ms = pos.inMilliseconds;
      setState(() => _playheadMs = ms);
      final active = _editor.activeRegion;
      if (_isPlaying && active != null && ms >= active.endMs) {
        _previewPlayer.pause();
      }
    });

    _playerStateSub = _previewPlayer.playerStateStream.listen((state) {
      if (!mounted) return;
      setState(() => _isPlaying = state.playing);
    });

    if (widget.initialFilePath != null) {
      _loadSource(widget.initialFilePath!);
    } else if (MediaRepository().activeAsset != null) {
      _loadAsset(MediaRepository().activeAsset!);
    }
  }

  @override
  void didUpdateWidget(covariant StudioEditorTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFilePath != null &&
        widget.requestId != _lastRequestId) {
      _lastRequestId = widget.requestId;
      _loadSource(widget.initialFilePath!);
    }
  }

  @override
  void dispose() {
    MediaRepository().removeListener(_repoListener);
    _editor.removeListener(_onEditorChanged);
    _editor.dispose();
    _posSub?.cancel();
    _playerStateSub?.cancel();
    _previewPlayer.dispose();
    _startController.dispose();
    _endController.dispose();
    _exportNameController.dispose();
    super.dispose();
  }

  void _onEditorChanged() {
    if (!mounted) return;
    final active = _editor.activeRegion;
    if (active != null) {
      final fmtStart = AudioEditorController.formatMs(active.startMs);
      final fmtEnd = AudioEditorController.formatMs(active.endMs);
      if (_startController.text != fmtStart) _startController.text = fmtStart;
      if (_endController.text != fmtEnd) _endController.text = fmtEnd;
    }
    setState(() {});
  }

  void _onRepoChanged() {
    if (!mounted || _suppressRepoSync) return;
    final active = MediaRepository().activeAsset;
    if (active != null && active.id != _lastSyncedAssetId) {
      _loadAsset(active);
    }
  }

  Future<void> _pickMediaSource() async {
    if (!kIsWeb && Platform.isAndroid) {
      final imported = await MediaRepository().importViaSaf(allowMultiple: false);
      if (imported.isNotEmpty) {
        await _loadAsset(imported.first);
      }
      return;
    }
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const [
        'mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus', 'aiff',
        'mp4', 'mkv', 'mov', 'webm', 'avi',
      ],
    );
    if (picked?.path != null) {
      await _loadSource(picked!.path!);
    }
  }

  Future<void> _loadAsset(MediaAsset asset) async {
    _lastSyncedAssetId = asset.id;
    await _loadSource(asset.executableInputRef, knownAsset: asset);
  }

  Future<void> _loadSource(String path, {MediaAsset? knownAsset}) async {
    await _previewPlayer.stop();
    setState(() {
      _isLoadingMedia = true;
      _isLoadingWaveform = true;
      _statusText = null;
      _waveform = null;
      _selectedTrackOrdinal = 0;
    });

    final repo = MediaRepository();
    var asset = knownAsset ??
        await repo.importUriOrPath(
          contentUri: path,
          filePath: path.startsWith('content://') ? null : path,
          analyzeNow: true,
        );
    if (asset != null && !asset.isAnalyzed) {
      asset = await repo.analyzeAsset(asset);
    }

    final media = asset != null
        ? asset.toMediaFile()
        : await MediaMetadataService().analyzeMediaFile(path);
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

    final durMs = media.duration.inMilliseconds;
    _editor.initialize(durMs > 0 ? durMs : 1000);
    _exportNameController.text =
        '${p.basenameWithoutExtension(asset?.displayName ?? media.fileName)}_edit';

    await _preparePreviewAudio(media.path, hasVideo: media.hasVideo, trackCount: media.audioTracks.length);

    if (!mounted) return;
    setState(() {
      _sourceMedia = media;
      _sourceAsset = asset;
      _isLoadingMedia = false;
      _playheadMs = 0;
    });

    await _decodeWaveform(
      media.path,
      sizeHint: media.sizeBytes,
      modifiedMsHint: asset?.modifiedAt.millisecondsSinceEpoch,
      audioStreamIndex: _selectedTrackOrdinal,
    );
  }

  Future<void> _preparePreviewAudio(
    String path, {
    required bool hasVideo,
    required int trackCount,
  }) async {
    try {
      await _previewPlayer.stop();
      // For multi-track videos or non-audio containers, extract selected audio stream to M4A preview
      if (hasVideo && trackCount > 0) {
        final extracted = await MediaMetadataService().extractAudioPreviewForEditor(
          uriOrPath: path,
          audioStreamIndex: _selectedTrackOrdinal,
        );
        if (extracted != null) {
          await _previewPlayer.setFilePath(extracted);
          return;
        }
      }
      if (path.startsWith('content://')) {
        await _previewPlayer.setAudioSource(AudioSource.uri(Uri.parse(path)));
      } else {
        await _previewPlayer.setFilePath(path);
      }
    } catch (_) {
      // Fallback extraction for unusual containers
      final extracted = await MediaMetadataService().extractAudioPreviewForEditor(
        uriOrPath: path,
        audioStreamIndex: _selectedTrackOrdinal,
      );
      if (extracted != null) {
        try {
          await _previewPlayer.setFilePath(extracted);
        } catch (_) {}
      }
    }
  }

  Future<void> _decodeWaveform(
    String path, {
    int? sizeHint,
    int? modifiedMsHint,
    int audioStreamIndex = 0,
  }) async {
    setState(() => _isLoadingWaveform = true);
    final res = await WaveformService().extractWaveform(
      path,
      targetSampleCount: 720,
      sizeHint: sizeHint ?? _sourceMedia?.sizeBytes,
      modifiedMsHint: modifiedMsHint ?? _sourceAsset?.modifiedAt.millisecondsSinceEpoch,
      audioStreamIndex: audioStreamIndex,
    );
    if (!mounted) return;
    setState(() {
      _waveform = res;
      _isLoadingWaveform = false;
    });
  }

  Future<void> _togglePreviewSelection() async {
    final active = _editor.activeRegion;
    if (_sourceMedia == null || active == null) return;
    if (_isPlaying) {
      await _previewPlayer.pause();
    } else {
      try {
        if (_playheadMs < active.startMs || _playheadMs >= active.endMs) {
          await _previewPlayer.seek(Duration(milliseconds: active.startMs));
        }
        await _previewPlayer.play();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Audio preview unavailable for this source container: $e')),
          );
        }
      }
    }
  }

  Future<void> _exportActive() async {
    final media = _sourceMedia;
    final active = _editor.activeRegion;
    if (media == null || active == null) return;

    setState(() {
      _isExporting = true;
      _exportProgress = 0.0;
      _statusText = 'Exporting active region...';
    });

    final outDir = await OutputManager().getActiveOutputDirectory();
    final fallbackName =
        p.basenameWithoutExtension(_sourceAsset?.displayName ?? media.fileName);
    final baseName = _exportNameController.text.trim().isEmpty
        ? '${fallbackName}_clip'
        : _exportNameController.text.trim();

    final res = await AudioEditorExportService().exportSingleRegion(
      sourcePath: media.path,
      outputDirectory: outDir.path,
      baseName: baseName,
      format: _exportFormat,
      region: active,
      audioStreamIndex: _selectedTrackOrdinal,
      onProgress: (pVal) {
        if (mounted) setState(() => _exportProgress = pVal);
      },
    );

    if (!mounted) return;
    setState(() {
      _isExporting = false;
      _statusText = res.success
          ? 'Exported cleanly: ${p.basename(res.outputPath)}'
          : (res.errorMessage ?? 'Export failed');
    });

    if (res.success) {
      await MediaRepository().registerGeneratedOutput(res.outputPath);
      widget.onExportCompleted?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported ${p.basename(res.outputPath)}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => OpenFilex.open(res.outputPath),
          ),
        ),
      );
    }
  }

  Future<void> _exportAllRegionsSeparate() async {
    final media = _sourceMedia;
    if (media == null || _editor.regions.isEmpty) return;

    setState(() {
      _isExporting = true;
      _exportProgress = 0.0;
      _statusText = 'Exporting ${_editor.regions.length} regions...';
    });

    final outDir = await OutputManager().getActiveOutputDirectory();
    final baseName = _exportNameController.text.trim().isEmpty
        ? p.basenameWithoutExtension(_sourceAsset?.displayName ?? media.fileName)
        : _exportNameController.text.trim();

    final results = await AudioEditorExportService().exportMultipleRegions(
      sourcePath: media.path,
      outputDirectory: outDir.path,
      baseName: baseName,
      format: _exportFormat,
      regions: _editor.regions,
      audioStreamIndex: _selectedTrackOrdinal,
      onProgress: (idx, total, prog) {
        if (mounted) {
          setState(() => _exportProgress = ((idx + prog) / total).clamp(0.0, 1.0));
        }
      },
    );

    if (!mounted) return;
    final okResults = results.where((r) => r.success).toList();
    for (final r in okResults) {
      await MediaRepository().registerGeneratedOutput(r.outputPath);
    }
    setState(() {
      _isExporting = false;
      _statusText = 'Exported ${okResults.length} / ${results.length} regions.';
    });
    if (okResults.isNotEmpty) widget.onExportCompleted?.call();
  }

  Future<void> _mergeRegions() async {
    final media = _sourceMedia;
    if (media == null || _editor.regions.isEmpty) return;

    setState(() {
      _isExporting = true;
      _exportProgress = 0.0;
      _statusText = 'Merging ${_editor.regions.length} regions seamlessly...';
    });

    final outDir = await OutputManager().getActiveOutputDirectory();
    final fallbackName =
        p.basenameWithoutExtension(_sourceAsset?.displayName ?? media.fileName);
    final baseName = _exportNameController.text.trim().isEmpty
        ? '${fallbackName}_merged'
        : '${_exportNameController.text.trim()}_merged';

    final res = await AudioEditorExportService().mergeRegionsToSingleFile(
      sourcePath: media.path,
      outputDirectory: outDir.path,
      baseName: baseName,
      format: _exportFormat,
      regions: _editor.regions,
      audioStreamIndex: _selectedTrackOrdinal,
      bitrateKbps: _exportBitrate,
      onProgress: (pVal) {
        if (mounted) setState(() => _exportProgress = pVal);
      },
    );

    if (!mounted) return;
    setState(() {
      _isExporting = false;
      _statusText = res.success
          ? 'Merged cleanly: ${p.basename(res.outputPath)}'
          : (res.errorMessage ?? 'Merge failed');
    });
    if (res.success) {
      await MediaRepository().registerGeneratedOutput(res.outputPath);
      widget.onExportCompleted?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Merged track saved: ${p.basename(res.outputPath)}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => OpenFilex.open(res.outputPath),
          ),
        ),
      );
    }
  }

  Future<void> _mergeExternalAudioFiles() async {
    List<String> paths = [];
    String firstName = 'merged';
    if (!kIsWeb && Platform.isAndroid) {
      final imported = await MediaRepository().importViaSaf(
        allowMultiple: true,
        mimeTypes: const ['audio/*'],
        selectImported: false,
      );
      paths = imported.map((a) => a.executableInputRef).toList();
      if (imported.isNotEmpty) {
        firstName = p.basenameWithoutExtension(imported.first.displayName);
      }
    } else {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus'],
      );
      paths = picked.map((e) => e.path).whereType<String>().toList();
      if (paths.isNotEmpty) {
        firstName = p.basenameWithoutExtension(paths.first);
      }
    }
    if (paths.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select at least 2 audio files to merge.')),
        );
      }
      return;
    }

    setState(() {
      _isExporting = true;
      _exportProgress = 0.0;
      _statusText = 'Merging ${paths.length} audio files...';
    });

    final outDir = await OutputManager().getActiveOutputDirectory();
    final res = await AudioEditorExportService().mergeAudioFiles(
      filePaths: paths,
      outputDirectory: outDir.path,
      baseName: '${firstName}_combined',
      format: _exportFormat,
      bitrateKbps: _exportBitrate,
      onProgress: (pVal) {
        if (mounted) setState(() => _exportProgress = pVal);
      },
    );

    if (!mounted) return;
    setState(() {
      _isExporting = false;
      _statusText = res.success
          ? 'Combined cleanly: ${p.basename(res.outputPath)}'
          : (res.errorMessage ?? 'Merge failed');
    });
    if (res.success) {
      await MediaRepository().registerGeneratedOutput(res.outputPath);
      widget.onExportCompleted?.call();
    }
  }

  void _applyTypedBounds() {
    final s = AudioEditorController.parseTimestampMs(_startController.text);
    final e = AudioEditorController.parseTimestampMs(_endController.text);
    if (s == null || e == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use MM:SS.mmm or seconds format.')),
      );
      return;
    }
    _editor.updateActiveRegionBounds(startMs: s, endMs: e);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = _sourceMedia;
    final active = _editor.activeRegion;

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
                selectedAssetId: _sourceAsset?.id,
                onSelectAsset: (asset) async {
                  await repo.setActiveAsset(asset);
                  await _loadAsset(asset);
                },
                onImportNewSaf: _isLoadingMedia || _isExporting ? null : _pickMediaSource,
              ),
            );
          },
        ),
        // Source Loader & External Merge Toolbar
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _isLoadingMedia || _isExporting ? null : _pickMediaSource,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text(media == null ? 'Load Audio / Video (SAF)' : (_sourceAsset?.displayName ?? media.fileName)),
            ),
            OutlinedButton.icon(
              onPressed: _isExporting ? null : _mergeExternalAudioFiles,
              icon: const Icon(Icons.merge_type_rounded, size: 18),
              label: const Text('Merge Files'),
            ),
          ],
        ),

        if (media != null && media.audioTracks.length > 1) ...[
          const SizedBox(height: 10),
          Text('Source Audio Track', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: media.audioTracks.map((t) {
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      'Track #${t.audioStreamIndex + 1} (${(t.language ?? 'und').toUpperCase()} • ${t.codec.toUpperCase()})',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: _selectedTrackOrdinal == t.audioStreamIndex,
                    onSelected: (_) async {
                      setState(() => _selectedTrackOrdinal = t.audioStreamIndex);
                      await _preparePreviewAudio(
                        media.path,
                        hasVideo: media.hasVideo,
                        trackCount: media.audioTracks.length,
                      );
                      await _decodeWaveform(
                        media.path,
                        audioStreamIndex: t.audioStreamIndex,
                      );
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ],

        if (_isLoadingMedia)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),

        if (media == null && !_isLoadingMedia) ...[
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                Icon(Icons.graphic_eq_rounded, size: 48, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                const Text(
                  'Waveform Audio Editor',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  'Load any audio or video track to decode its real waveform, zoom to millisecond precision, split sections, add fades, and merge or export.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],

        if (media != null && !_isLoadingMedia && active != null) ...[
          const SizedBox(height: 14),
          WaveformEditorWidget(
            controller: _editor,
            waveform: _waveform,
            isLoadingWaveform: _isLoadingWaveform,
            playheadMs: _playheadMs,
            onSeekMs: (ms) async {
              setState(() => _playheadMs = ms);
              await _previewPlayer.seek(Duration(milliseconds: ms));
            },
            onRetryWaveform: () => _decodeWaveform(
              media.path,
              audioStreamIndex: _selectedTrackOrdinal,
            ),
          ),

          const SizedBox(height: 10),
          // Zoom, Split, Undo, Redo & Playback Row
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: _togglePreviewSelection,
                icon: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                tooltip: _isPlaying ? 'Pause' : 'Play selection',
              ),
              const SizedBox(width: 6),
              Text(
                AudioEditorController.formatMs(_playheadMs),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                onPressed: () {
                  final ok = _editor.splitActiveRegionAt(_playheadMs);
                  if (!ok && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Move playhead inside the active region (>200ms from edges) to split.')),
                    );
                  }
                },
                icon: const Icon(Icons.call_split_rounded),
                tooltip: 'Split at playhead',
              ),
              IconButton(
                onPressed: _editor.canUndo ? _editor.undo : null,
                icon: const Icon(Icons.undo_rounded),
                tooltip: 'Undo',
              ),
              IconButton(
                onPressed: _editor.canRedo ? _editor.redo : null,
                icon: const Icon(Icons.redo_rounded),
                tooltip: 'Redo',
              ),
            ],
          ),

          // Timeline Zoom Slider
          Row(
            children: [
              const Icon(Icons.zoom_in_rounded, size: 18),
              Expanded(
                child: Slider(
                  value: _editor.zoomFactor,
                  min: 1.0,
                  max: 20.0,
                  divisions: 19,
                  label: '${_editor.zoomFactor.toStringAsFixed(0)}x',
                  onChanged: _editor.setZoom,
                ),
              ),
              Text(
                '${_editor.zoomFactor.toStringAsFixed(0)}x',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),

          // Multi-Region Chips
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                ...List.generate(_editor.regions.length, (i) {
                  final r = _editor.regions[i];
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text('${r.label} (${AudioEditorController.formatMs(r.durationMs)})', style: const TextStyle(fontSize: 11)),
                      selected: i == _editor.selectedRegionIndex,
                      onSelected: (_) => _editor.selectRegion(i),
                      onDeleted: _editor.regions.length > 1
                          ? () {
                              _editor.selectRegion(i);
                              _editor.deleteActiveRegion();
                            }
                          : null,
                    ),
                  );
                }),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('Add Region', style: TextStyle(fontSize: 11)),
                  onPressed: () => _editor.addRegion(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),
          // Millisecond Start & End Controls + Nudge Buttons
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _startController,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Start (MM:SS.mmm)',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _applyTypedBounds(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _endController,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'End (MM:SS.mmm)',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _applyTypedBounds(),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                onPressed: _applyTypedBounds,
                icon: const Icon(Icons.check_rounded, size: 18),
                tooltip: 'Apply timestamps',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ActionChip(
                label: const Text('Start -100ms', style: TextStyle(fontSize: 11)),
                onPressed: () => _editor.updateActiveRegionBounds(startMs: active.startMs - 100),
              ),
              ActionChip(
                label: const Text('Start +100ms', style: TextStyle(fontSize: 11)),
                onPressed: () => _editor.updateActiveRegionBounds(startMs: active.startMs + 100),
              ),
              ActionChip(
                label: const Text('End -100ms', style: TextStyle(fontSize: 11)),
                onPressed: () => _editor.updateActiveRegionBounds(endMs: active.endMs - 100),
              ),
              ActionChip(
                label: const Text('End +100ms', style: TextStyle(fontSize: 11)),
                onPressed: () => _editor.updateActiveRegionBounds(endMs: active.endMs + 100),
              ),
            ],
          ),

          const SizedBox(height: 12),
          // Fades
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Fade-In: ${active.fadeInSec.toStringAsFixed(1)}s', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    Slider(
                      value: active.fadeInSec.clamp(0.0, 10.0),
                      min: 0.0,
                      max: 10.0,
                      divisions: 20,
                      onChanged: (v) => _editor.updateActiveFades(fadeInSec: v),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Fade-Out: ${active.fadeOutSec.toStringAsFixed(1)}s', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    Slider(
                      value: active.fadeOutSec.clamp(0.0, 10.0),
                      min: 0.0,
                      max: 10.0,
                      divisions: 20,
                      onChanged: (v) => _editor.updateActiveFades(fadeOutSec: v),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const Divider(height: 24),
          // Export Settings & Actions
          TextField(
            controller: _exportNameController,
            decoration: const InputDecoration(
              labelText: 'Export Base File Name',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                AudioFormat.m4a,
                AudioFormat.mp3,
                AudioFormat.wav,
                AudioFormat.flac,
                AudioFormat.ogg,
                AudioFormat.opus,
              ].map((fmt) {
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(fmt.extension.toUpperCase(), style: const TextStyle(fontSize: 11)),
                    selected: _exportFormat == fmt,
                    onSelected: (_) => setState(() {
                      _exportFormat = fmt;
                      _exportBitrate = fmt.defaultBitrate;
                    }),
                  ),
                );
              }).toList(),
            ),
          ),

          if (_isExporting) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _exportProgress > 0 ? _exportProgress : null),
          ],
          if (_statusText != null) ...[
            const SizedBox(height: 8),
            Text(_statusText!, style: TextStyle(fontSize: 12, color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _isExporting ? null : _exportActive,
                icon: const Icon(Icons.file_download_rounded, size: 18),
                label: const Text('Export Active Region'),
              ),
              if (_editor.regions.length > 1) ...[
                FilledButton.tonalIcon(
                  onPressed: _isExporting ? null : _exportAllRegionsSeparate,
                  icon: const Icon(Icons.burst_mode_rounded, size: 18),
                  label: Text('Export All (${_editor.regions.length})'),
                ),
                OutlinedButton.icon(
                  onPressed: _isExporting ? null : _mergeRegions,
                  icon: const Icon(Icons.merge_rounded, size: 18),
                  label: const Text('Merge Regions'),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
