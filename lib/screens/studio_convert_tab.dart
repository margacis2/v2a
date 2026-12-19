import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/audio_processing_config.dart';
import '../models/conversion_config.dart';
import '../models/conversion_job.dart';
import '../models/media_asset.dart';
import '../models/media_file.dart';
import '../providers/app_state_provider.dart';
import '../services/conversion_planner.dart';
import '../services/job_queue_service.dart';
import '../services/media_metadata_service.dart';
import '../services/media_repository.dart';
import '../services/native_bridge_ffi.dart';
import '../services/output_manager.dart';
import '../widgets/audio_processing_panel.dart';
import '../widgets/audio_trimmer_widget.dart';
import '../widgets/bitrate_selector_widget.dart';
import '../widgets/device_resource_panel.dart';
import 'media_details_screen.dart';
import 'studio_screen.dart';
import 'video_player_screen.dart';

class StudioConvertTab extends StatefulWidget {
  final StudioLaunchRequest? launchRequest;
  final VoidCallback? onJobsEnqueued;
  final ValueChanged<String>? onOpenInEditor;

  const StudioConvertTab({
    super.key,
    this.launchRequest,
    this.onJobsEnqueued,
    this.onOpenInEditor,
  });

  @override
  State<StudioConvertTab> createState() => _StudioConvertTabState();
}

class _StudioConvertTabState extends State<StudioConvertTab> {
  static const _supportedExts = {
    'mp4', 'mkv', 'mov', 'avi', 'webm', 'flv', '3gp', 'mpeg', 'mpg',
    'ts', 'm4v', 'wmv', 'mp3', 'aac', 'm4a', 'wav', 'flac', 'ogg', 'opus', 'aiff', 'aif',
  };

  final List<MediaFile> _files = [];
  final Map<String, MediaAsset> _assetsByPath = {};
  final Set<String> _selectedFilePaths = {};
  int _activeIndex = 0;
  final Map<String, AudioFormat> _perFileFormatOverrides = {};
  final Map<String, int> _perFileTrackOverrides = {};

  bool _isInspecting = false;
  String _inspectStatus = '';
  int? _lastRequestId;
  String? _lastSyncedRepoSelectionKey;
  bool _suppressRepoListener = false;

  // Global defaults synced from AppState & user selection
  ConversionPreset _preset = ConversionPreset.custom;
  AudioFormat _format = AudioFormat.mp3;
  int _bitrateKbps = 192;
  bool _useVbr = false;
  int _sampleRateHz = 0;
  int _selectedTrackOrdinal = 0;
  double _volumeGainDb = 0.0;
  bool _normalizeLoudness = false;
  double _fadeInSec = 0.0;
  double _fadeOutSec = 0.0;
  bool _removeSilence = false;
  AudioProcessingConfig _processing = const AudioProcessingConfig();

  int _trimStartMs = 0;
  int _trimEndMs = 0;

  DestinationMode _destinationMode = DestinationMode.configuredDirectory;
  String _configuredDir = '';

  // Metadata
  bool _preserveMetadata = true;
  String? _artworkPath;
  final _fileNameController = TextEditingController();
  final _titleController = TextEditingController();
  final _artistController = TextEditingController();
  final _albumController = TextEditingController();
  final _genreController = TextEditingController();
  final _yearController = TextEditingController();
  final _trackController = TextEditingController();

  // Shared MediaRepository state listener
  late final VoidCallback _repoListener;

  @override
  void initState() {
    super.initState();
    _initDefaults();
    _repoListener = _onRepoChanged;
    MediaRepository().addListener(_repoListener);
    _consumeLaunchRequest(widget.launchRequest);
    if (widget.launchRequest == null || widget.launchRequest!.filePaths.isEmpty) {
      _syncFromSharedRepositoryIfNeeded();
    }
  }

  @override
  void didUpdateWidget(covariant StudioConvertTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.launchRequest != null &&
        widget.launchRequest!.requestId != _lastRequestId) {
      _consumeLaunchRequest(widget.launchRequest);
    }
  }

  Future<void> _initDefaults() async {
    final appState = Provider.of<AppStateProvider?>(context, listen: false);
    final dir = await OutputManager().getActiveOutputDirectory();
    if (!mounted) return;
    setState(() {
      _configuredDir = dir.path;
      if (appState != null) {
        _format = appState.defaultFormat;
        _bitrateKbps = appState.defaultBitrate;
      }
    });
  }

  void _consumeLaunchRequest(StudioLaunchRequest? req) {
    if (req == null) return;
    _lastRequestId = req.requestId;
    if (req.preset != null) {
      _applyPreset(req.preset!);
    }
    if (req.format != null) {
      setState(() {
        _preset = ConversionPreset.custom;
        _format = req.format!;
        _bitrateKbps = req.format!.defaultBitrate;
        if (!req.format!.supportsVbr) _useVbr = false;
      });
    }
    if (req.filePaths.isNotEmpty) {
      _loadPaths(req.filePaths);
    }
  }

  @override
  void dispose() {
    MediaRepository().removeListener(_repoListener);
    _fileNameController.dispose();
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _genreController.dispose();
    _yearController.dispose();
    _trackController.dispose();
    super.dispose();
  }

  void _onRepoChanged() {
    if (!mounted || _suppressRepoListener) return;
    _syncFromSharedRepositoryIfNeeded();
  }

  Future<void> _syncFromSharedRepositoryIfNeeded() async {
    final repo = MediaRepository();
    final batch = repo.selectedAssets;
    final active = repo.activeAsset;
    final targetAssets = batch.isNotEmpty
        ? batch
        : (active != null ? <MediaAsset>[active] : <MediaAsset>[]);
    if (targetAssets.isEmpty) return;

    final key = '${repo.activeAssetId}|${targetAssets.map((a) => a.id).join(',')}';
    if (key == _lastSyncedRepoSelectionKey) return;
    _lastSyncedRepoSelectionKey = key;
    await _loadMediaAssets(targetAssets);
  }

  Future<void> _pickFiles() async {
    if (!kIsWeb && Platform.isAndroid) {
      final imported = await MediaRepository().importViaSaf(allowMultiple: true);
      if (imported.isNotEmpty && mounted) {
        await _loadMediaAssets(imported);
      }
      return;
    }
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _supportedExts.toList(),
    );
    final paths = picked.map((f) => f.path).whereType<String>().toList();
    if (paths.isNotEmpty) {
      await _loadPaths(paths);
    }
  }

  Future<void> _pickFolder() async {
    final dirPath = await FilePicker.getDirectoryPath();
    if (dirPath == null || dirPath.isEmpty) return;

    setState(() {
      _isInspecting = true;
      _inspectStatus = 'Scanning folder...';
    });

    final collected = <String>[];
    try {
      await for (final entity in Directory(dirPath).list(recursive: false, followLinks: false)) {
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase().replaceAll('.', '');
          if (_supportedExts.contains(ext)) {
            collected.add(entity.path);
          }
        }
      }
    } catch (_) {}

    if (collected.isEmpty && mounted) {
      setState(() => _isInspecting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No supported media files found in selected folder.')),
      );
      return;
    }

    await _loadPaths(collected);
  }

  Future<void> _loadMediaAssets(List<MediaAsset> assets) async {
    if (assets.isEmpty) return;
    setState(() {
      _isInspecting = true;
      _inspectStatus = 'Analyzing ${assets.length} shared media item(s)...';
    });

    final repo = MediaRepository();
    final newlyLoaded = <MediaFile>[];
    for (var i = 0; i < assets.length; i++) {
      var asset = assets[i];
      if (!asset.isAnalyzed) {
        if (mounted) {
          setState(() {
            _inspectStatus = 'Analyzing ${i + 1} / ${assets.length}: ${asset.displayName}';
          });
        }
        asset = await repo.analyzeAsset(asset);
      }
      final ref = asset.executableInputRef;
      _assetsByPath[ref] = asset;
      if (_files.any((existing) => existing.path == ref)) continue;
      newlyLoaded.add(asset.toMediaFile());
    }

    if (!mounted) return;
    setState(() {
      _files.addAll(newlyLoaded);
      _isInspecting = false;
      _inspectStatus = '';
    });

    if (_files.isNotEmpty) {
      final targetIndex = newlyLoaded.isNotEmpty
          ? _files.indexWhere((f) => f.path == newlyLoaded.first.path)
          : _activeIndex.clamp(0, _files.length - 1);
      await _selectActiveFile(targetIndex >= 0 ? targetIndex : 0);
    }
  }

  Future<void> _loadPaths(List<String> paths) async {
    setState(() {
      _isInspecting = true;
      _inspectStatus = 'Inspecting ${paths.length} media file(s)...';
    });

    final repo = MediaRepository();
    final metaService = MediaMetadataService();
    final analyzedList = <MediaFile>[];
    MediaAsset? firstAsset;
    for (var i = 0; i < paths.length; i++) {
      final path = paths[i];
      if (mounted) {
        setState(() {
          _inspectStatus = 'Probing ${i + 1} / ${paths.length}: ${p.basename(path)}';
        });
      }
      final imported = await repo.importUriOrPath(
        contentUri: path,
        filePath: path.startsWith('content://') ? null : path,
        analyzeNow: true,
      );
      final media = imported != null
          ? imported.toMediaFile()
          : await metaService.analyzeMediaFile(path);
      final asset = imported ?? MediaAsset.fromMediaFile(media);
      _assetsByPath[media.path] = asset;
      firstAsset ??= asset;
      if (_files.any((existing) => existing.path == media.path)) continue;
      analyzedList.add(media);
    }

    if (firstAsset != null) {
      _suppressRepoListener = true;
      try {
        await repo.setActiveAsset(firstAsset);
        _lastSyncedRepoSelectionKey =
            '${repo.activeAssetId}|${repo.selectedAssetIds.join(',')}';
      } finally {
        _suppressRepoListener = false;
      }
    }

    if (!mounted) return;
    setState(() {
      _files.addAll(analyzedList);
      _isInspecting = false;
      _inspectStatus = '';
    });

    if (_files.isNotEmpty) {
      await _selectActiveFile(_activeIndex.clamp(0, _files.length - 1));
    }
  }

  Future<void> _selectActiveFile(int index) async {
    if (index < 0 || index >= _files.length) return;
    final media = _files[index];
    setState(() {
      _activeIndex = index;
      _trimStartMs = 0;
      _trimEndMs = media.duration.inMilliseconds;
      _selectedTrackOrdinal = _perFileTrackOverrides[media.path] ?? 0;
    });

    _fileNameController.text = p.basenameWithoutExtension(media.fileName);
    final tags = media.embeddedTags;
    _titleController.text = tags?.title ?? p.basenameWithoutExtension(media.fileName);
    _artistController.text = tags?.artist ?? '';
    _albumController.text = tags?.album ?? '';
    _genreController.text = tags?.genre ?? '';
    _yearController.text = tags?.year ?? '';
    _trackController.text = tags?.trackNumber ?? '';

    final asset = _assetsByPath[media.path];
    if (asset != null) {
      _suppressRepoListener = true;
      try {
        await MediaRepository().setActiveAsset(asset);
        _lastSyncedRepoSelectionKey =
            '${MediaRepository().activeAssetId}|${MediaRepository().selectedAssetIds.join(',')}';
      } finally {
        _suppressRepoListener = false;
      }
      if ((media.thumbnailPath == null || media.thumbnailPath!.isEmpty) && media.hasVideo) {
        final thumb = await MediaRepository().ensureThumbnail(asset);
        if (thumb != null && mounted) {
          setState(() {
            _assetsByPath[media.path] = asset.copyWith(thumbnailPath: thumb);
          });
        }
      }
    }
  }

  void _applyPreset(ConversionPreset preset) {
    setState(() {
      _preset = preset;
      if (preset != ConversionPreset.custom) {
        _format = preset.format;
        _bitrateKbps = preset.bitrate;
        _sampleRateHz = preset.sampleRate;
        _normalizeLoudness = preset.normalizeLoudness;
        if (!preset.format.supportsVbr) _useVbr = false;
      }
    });
  }

  ConversionPlan? _computeActivePlan() {
    if (_files.isEmpty) return null;
    final media = _files[_activeIndex];
    final effectiveFormat = _perFileFormatOverrides[media.path] ?? _format;
    final trackOrd = _perFileTrackOverrides[media.path] ?? _selectedTrackOrdinal;

    final previewJob = _buildJobForMedia(
      media: media,
      targetFormat: effectiveFormat,
      trackOrdinal: trackOrd,
      outputDirectory: _configuredDir.isEmpty ? Directory.systemTemp.path : _configuredDir,
      useCustomName: true,
    );
    return SmartConversionPlanner.plan(previewJob);
  }

  ConversionJob _buildJobForMedia({
    required MediaFile media,
    required AudioFormat targetFormat,
    required int trackOrdinal,
    required String outputDirectory,
    required bool useCustomName,
  }) {
    final track = media.trackBySelection(audioStreamIndex: trackOrdinal);
    final rawBase = useCustomName && _fileNameController.text.trim().isNotEmpty
        ? _fileNameController.text.trim()
        : p.basenameWithoutExtension(media.fileName);

    final requestedFileName = '$rawBase.${targetFormat.extension}';
    final isSingle = _files.length == 1;

    final tags = AudioMetadataTags(
      title: isSingle && _titleController.text.trim().isNotEmpty
          ? _titleController.text.trim()
          : (media.embeddedTags?.title ?? rawBase),
      artist: isSingle ? _artistController.text.trim() : media.embeddedTags?.artist,
      album: isSingle ? _albumController.text.trim() : media.embeddedTags?.album,
      genre: isSingle ? _genreController.text.trim() : media.embeddedTags?.genre,
      year: isSingle ? _yearController.text.trim() : media.embeddedTags?.year,
      trackNumber: isSingle ? _trackController.text.trim() : media.embeddedTags?.trackNumber,
      artworkPath: isSingle ? _artworkPath : null,
      preserveMetadata: _preserveMetadata,
    );

    final canCopy = _preset == ConversionPreset.fastestCompatible &&
        SmartConversionPlanner.isStreamCopyCompatible(
          track?.codec ?? 'unknown',
          targetFormat,
        ) &&
        !_processing.hasAnyProcessing &&
        !_normalizeLoudness &&
        _volumeGainDb.abs() < 0.05 &&
        _fadeInSec == 0.0 &&
        _fadeOutSec == 0.0 &&
        !_removeSilence;

    return ConversionJob(
      id: const Uuid().v4(),
      sourcePath: media.path,
      sourceFileName: media.fileName,
      sourceSizeBytes: media.sizeBytes,
      sourceDurationMs: media.duration.inMilliseconds,
      selectedAudioTrackIndex: track?.index ?? 0,
      audioStreamIndex: track?.audioStreamIndex ?? trackOrdinal,
      selectedAudioCodec: track?.codec ?? 'unknown',
      sourceChannels: track?.channels ?? 2,
      sourceSampleRateHz: track?.sampleRate ?? 48000,
      format: targetFormat,
      mode: canCopy
          ? ConversionMode.fastestCompatible
          : (targetFormat.isLossless ? ConversionMode.lossless : ConversionMode.reEncode),
      preset: _preset,
      bitrateKbps: targetFormat.isLossy ? _bitrateKbps : targetFormat.defaultBitrate,
      vbrEnabled: targetFormat.supportsVbr && _useVbr,
      sampleRateHz: _sampleRateHz,
      volumeGainDb: _volumeGainDb,
      normalizeLoudness: _normalizeLoudness,
      fadeInSec: _fadeInSec,
      fadeOutSec: _fadeOutSec,
      trimStartMs: isSingle ? _trimStartMs : 0,
      trimEndMs: isSingle ? _trimEndMs : 0,
      trimSilence: _removeSilence,
      silenceTrimMode: _removeSilence
          ? SilenceTrimMode.leadingAndTrailing
          : SilenceTrimMode.leadingAndTrailing,
      processing: _processing,
      requestedFileName: requestedFileName,
      outputDirectory: outputDirectory,
      destinationMode: _destinationMode,
      metadata: tags,
    );
  }

  Future<void> _enqueueAll() async {
    final validFiles = _files.where((f) => !f.isCorrupted && f.hasAudio).toList();
    if (validFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one valid media file with an audio track.')),
      );
      return;
    }

    String targetDir = _configuredDir;
    if (targetDir.isEmpty) {
      targetDir = (await OutputManager().getActiveOutputDirectory()).path;
    }

    final jobs = <ConversionJob>[];
    for (final media in validFiles) {
      final jobDir = (!media.path.startsWith('content://') &&
              _destinationMode == DestinationMode.besideOriginalFile)
          ? p.dirname(media.path)
          : targetDir;
      final fmt = _perFileFormatOverrides[media.path] ?? _format;
      final trackOrd = _perFileTrackOverrides[media.path] ??
          (media.path == _files[_activeIndex].path ? _selectedTrackOrdinal : 0);

      jobs.add(
        _buildJobForMedia(
          media: media,
          targetFormat: fmt,
          trackOrdinal: trackOrd,
          outputDirectory: jobDir,
          useCustomName: validFiles.length == 1,
        ),
      );
    }

    final queue = Provider.of<JobQueueService>(context, listen: false);
    if (jobs.length == 1) {
      await queue.enqueueJob(jobs.first);
    } else {
      await queue.enqueueBatch(jobs);
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          jobs.length == 1
              ? 'Queued ${jobs.first.requestedFileName}'
              : 'Enqueued ${jobs.length} conversion jobs',
        ),
      ),
    );
    widget.onJobsEnqueued?.call();
  }

  Future<void> _openTrimDialog(MediaFile media) async {
    final res = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => AudioTrimmerDialog(
        totalDurationMs: media.duration.inMilliseconds,
        initialStartMs: _trimStartMs,
        initialEndMs: _trimEndMs > 0 ? _trimEndMs : media.duration.inMilliseconds,
      ),
    );
    if (res != null && mounted) {
      setState(() {
        _trimStartMs = res['startMs'] ?? 0;
        _trimEndMs = res['endMs'] ?? media.duration.inMilliseconds;
      });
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

  String _estimateFormatBytesLabel(MediaFile media, AudioFormat fmt) {
    final est = NativeBridgeFfi().estimateOutputBytes(
      durationMs: media.duration.inMilliseconds,
      bitrateKbps: _bitrateKbps,
      sampleRate: _sampleRateHz,
      channels: 2,
      formatCode: NativeBridgeFfi.formatCodeForExtension(fmt.extension),
    );
    if (est <= 0) return '';
    if (est < 1024 * 1024) return ' • ~${(est / 1024).toStringAsFixed(0)} KB';
    return ' • ~${(est / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _openLibraryPickerSheet() async {
    final repo = MediaRepository();
    final picked = await showModalBottomSheet<List<MediaAsset>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final chosen = <String>{};
        return DefaultTabController(
          length: 2,
          child: StatefulBuilder(
            builder: (ctx, setSheetState) {
              final videos = repo.videos;
              final audios = repo.audios;
              Widget buildList(List<MediaAsset> list, bool isVideo) {
                if (list.isEmpty) {
                  return Center(
                    child: Text(
                      isVideo ? 'No videos in Media Library yet' : 'No audio files in Media Library yet',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (c, idx) {
                    final a = list[idx];
                    final checked = chosen.contains(a.id);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (v) => setSheetState(() {
                        if (v == true) {
                          chosen.add(a.id);
                        } else {
                          chosen.remove(a.id);
                        }
                      }),
                      secondary: Icon(isVideo ? Icons.movie_outlined : Icons.music_note_rounded),
                      title: Text(a.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${isVideo ? "VIDEO" : "AUDIO"} • ${a.formattedDuration} • ${a.formattedSize}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    );
                  },
                );
              }

              return SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.72,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Add from Media Library',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                          ),
                          FilledButton(
                            onPressed: chosen.isEmpty
                                ? null
                                : () {
                                    final all = [...videos, ...audios];
                                    Navigator.of(ctx).pop(
                                      all.where((a) => chosen.contains(a.id)).toList(),
                                    );
                                  },
                            child: Text('Add (${chosen.length})'),
                          ),
                        ],
                      ),
                    ),
                    const TabBar(
                      tabs: [
                        Tab(text: 'Videos'),
                        Tab(text: 'Audio'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          buildList(videos, true),
                          buildList(audios, false),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
    if (picked != null && picked.isNotEmpty) {
      await _loadMediaAssets(picked);
    }
  }

  String _formatSampleRate(int hz) {
    if (hz == 0) return 'Original';
    if (hz == 22050) return '22.05 kHz';
    if (hz == 44100) return '44.1 kHz';
    return '${hz ~/ 1000} kHz';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeMedia = _files.isNotEmpty ? _files[_activeIndex] : null;
    final activeFormat = activeMedia != null
        ? (_perFileFormatOverrides[activeMedia.path] ?? _format)
        : _format;
    final activePlan = _computeActivePlan();

    final appState = Provider.of<AppStateProvider>(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
      children: [
        if (appState.showResourceMonitor)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: DeviceResourcePanel(compact: true),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _isInspecting ? null : _pickFiles,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(_files.isEmpty ? 'Add Files (SAF)' : 'Add Files'),
            ),
            FilledButton.tonalIcon(
              onPressed: _isInspecting ? null : _openLibraryPickerSheet,
              icon: const Icon(Icons.video_library_outlined, size: 18),
              label: const Text('From Library'),
            ),
            if (kIsWeb || !Platform.isAndroid)
              FilledButton.tonalIcon(
                onPressed: _isInspecting ? null : _pickFolder,
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('Import Folder'),
              ),
            if (_files.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    if (_selectedFilePaths.length == _files.length) {
                      _selectedFilePaths.clear();
                    } else {
                      _selectedFilePaths
                        ..clear()
                        ..addAll(_files.map((f) => f.path));
                    }
                  });
                },
                icon: Icon(
                  _selectedFilePaths.length == _files.length
                      ? Icons.deselect_rounded
                      : Icons.select_all_rounded,
                  size: 18,
                ),
                label: Text(_selectedFilePaths.length == _files.length ? 'Deselect All' : 'Select All'),
              ),
            if (_selectedFilePaths.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _files.removeWhere((f) => _selectedFilePaths.contains(f.path));
                    for (final path in _selectedFilePaths) {
                      _assetsByPath.remove(path);
                      _perFileFormatOverrides.remove(path);
                      _perFileTrackOverrides.remove(path);
                    }
                    _selectedFilePaths.clear();
                    _activeIndex = _files.isEmpty ? 0 : _activeIndex.clamp(0, _files.length - 1);
                    if (_files.isNotEmpty) _selectActiveFile(_activeIndex);
                  });
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text('Remove (${_selectedFilePaths.length})'),
              ),
            if (_files.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _files.clear();
                    _assetsByPath.clear();
                    _selectedFilePaths.clear();
                    _perFileFormatOverrides.clear();
                    _perFileTrackOverrides.clear();
                    _activeIndex = 0;
                  });
                },
                icon: const Icon(Icons.clear_all_rounded, size: 18),
                label: const Text('Clear Queue'),
              ),
          ],
        ),

        if (_isInspecting) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Expanded(child: Text(_inspectStatus, style: const TextStyle(fontSize: 12))),
            ],
          ),
        ],

        if (_files.isEmpty && !_isInspecting) ...[
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                Icon(Icons.audio_file_rounded, size: 48, color: theme.colorScheme.primary),
                const SizedBox(height: 12),
                const Text(
                  'Audio Conversion Studio',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  'Select one or many video/audio files or import a folder. Configure per-file output formats, audio stream selection, 10-band EQ, loudness normalization, and ID3/MP4/Vorbis metadata.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],

        if (activeMedia != null) ...[
          const SizedBox(height: 14),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Column(
              children: List.generate(_files.length, (i) {
                final f = _files[i];
                final isSelected = i == _activeIndex;
                final perFmt = _perFileFormatOverrides[f.path] ?? _format;
                return ListTile(
                  selected: isSelected,
                  leading: Checkbox(
                    value: _selectedFilePaths.contains(f.path),
                    onChanged: (v) {
                      setState(() {
                        if (v == true) {
                          _selectedFilePaths.add(f.path);
                        } else {
                          _selectedFilePaths.remove(f.path);
                        }
                      });
                    },
                  ),
                  title: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: f.hasVideo
                              ? theme.colorScheme.secondaryContainer
                              : theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          f.hasVideo ? 'VIDEO' : 'AUDIO',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: f.hasVideo
                                ? theme.colorScheme.onSecondaryContainer
                                : theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          f.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    f.isCorrupted
                        ? (f.validationError ?? 'Invalid media file')
                        : '${f.formattedDuration} • ${f.formattedSize} • ${f.audioTracks.length} track(s)${_estimateFormatBytesLabel(f, perFmt)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: f.isCorrupted ? theme.colorScheme.error : null,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_files.length > 1 && !f.isCorrupted)
                        DropdownButton<AudioFormat>(
                          value: perFmt,
                          underline: const SizedBox.shrink(),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.primary,
                          ),
                          items: AudioFormat.values
                              .map(
                                (fmt) => DropdownMenuItem(
                                  value: fmt,
                                  child: Text(fmt.extension.toUpperCase()),
                                ),
                              )
                              .toList(),
                          onChanged: (fmt) {
                            if (fmt != null) {
                              setState(() => _perFileFormatOverrides[f.path] = fmt);
                            }
                          },
                        ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          setState(() {
                            _files.removeAt(i);
                            if (_files.isNotEmpty) {
                              _activeIndex = _activeIndex.clamp(0, _files.length - 1);
                              _selectActiveFile(_activeIndex);
                            }
                          });
                        },
                      ),
                    ],
                  ),
                  onTap: () => _selectActiveFile(i),
                );
              }),
            ),
          ),

          if (!activeMedia.isCorrupted) ...[
            const SizedBox(height: 12),
            _buildSafePreviewCard(theme, activeMedia),

            if (activeMedia.audioTracks.length > 1) ...[
              const SizedBox(height: 14),
              Text('Audio Track Selection', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: activeMedia.audioTracks.map((track) {
                  final selected = (_perFileTrackOverrides[activeMedia.path] ?? _selectedTrackOrdinal) == track.audioStreamIndex;
                  return ChoiceChip(
                    label: Text(
                      'Track #${track.audioStreamIndex + 1} (${(track.language ?? 'und').toUpperCase()} • ${track.codec.toUpperCase()} ${track.channels}ch)',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: selected,
                    onSelected: (_) {
                      setState(() {
                        _selectedTrackOrdinal = track.audioStreamIndex;
                        _perFileTrackOverrides[activeMedia.path] = track.audioStreamIndex;
                      });
                    },
                  );
                }).toList(),
              ),
            ],

            if (activePlan != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: (activePlan.useStreamCopy ? Colors.green : theme.colorScheme.primary)
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: (activePlan.useStreamCopy ? Colors.green : theme.colorScheme.primary)
                        .withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          activePlan.useStreamCopy ? Icons.bolt_rounded : Icons.tune_rounded,
                          size: 18,
                          color: activePlan.useStreamCopy ? Colors.green : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          activePlan.method.label,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(activePlan.reason, style: const TextStyle(fontSize: 12)),
                    for (final warn in activePlan.warnings) ...[
                      const SizedBox(height: 4),
                      Text('Note: $warn', style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
                    ],
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),
            Text('Extraction Preset', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: ConversionPreset.values.map((preset) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(preset.label, style: const TextStyle(fontSize: 12)),
                      selected: _preset == preset,
                      onSelected: (_) => _applyPreset(preset),
                    ),
                  );
                }).toList(),
              ),
            ),

            const SizedBox(height: 16),
            Text('Output Format', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AudioFormat.values.map((fmt) {
                final selected = activeFormat == fmt;
                return ChoiceChip(
                  label: Text(fmt.label, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  onSelected: (_) {
                    setState(() {
                      _preset = ConversionPreset.custom;
                      _format = fmt;
                      _perFileFormatOverrides[activeMedia.path] = fmt;
                      _bitrateKbps = fmt.defaultBitrate;
                      if (!fmt.supportsVbr) _useVbr = false;
                    });
                  },
                );
              }).toList(),
            ),

            const SizedBox(height: 16),
            BitrateSelectorWidget(
              format: activeFormat,
              selectedBitrate: _bitrateKbps,
              onBitrateChanged: (b) => setState(() {
                _preset = ConversionPreset.custom;
                _bitrateKbps = b;
              }),
            ),
            if (activeFormat.supportsVbr)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Variable Bitrate (VBR)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _useVbr ? 'Adaptive quality around target bitrate' : 'Constant Bitrate (CBR)',
                  style: const TextStyle(fontSize: 12),
                ),
                value: _useVbr,
                onChanged: (v) => setState(() => _useVbr = v),
              ),

            const SizedBox(height: 12),
            Text('Sample Rate', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [0, 8000, 16000, 22050, 32000, 44100, 48000, 96000].map((hz) {
                return ChoiceChip(
                  label: Text(_formatSampleRate(hz), style: const TextStyle(fontSize: 11)),
                  selected: _sampleRateHz == hz,
                  onSelected: (_) => setState(() => _sampleRateHz = hz),
                );
              }).toList(),
            ),

            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Volume Gain', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                Text(
                  '${_volumeGainDb >= 0 ? '+' : ''}${_volumeGainDb.toStringAsFixed(1)} dB',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            Slider(
              value: _volumeGainDb,
              min: -12.0,
              max: 18.0,
              divisions: 30,
              onChanged: (v) => setState(() => _volumeGainDb = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('EBU R128 Loudness Normalization', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: const Text('Target -16 LUFS uniform listening loudness', style: TextStyle(fontSize: 12)),
              value: _normalizeLoudness,
              onChanged: (v) => setState(() => _normalizeLoudness = v),
            ),

            if (_files.length == 1) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.content_cut_rounded),
                title: const Text('Trim Range', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _trimStartMs == 0 && _trimEndMs >= activeMedia.duration.inMilliseconds
                      ? 'Full duration (${activeMedia.formattedDuration})'
                      : '${(_trimStartMs / 1000).toStringAsFixed(1)}s -> ${(_trimEndMs / 1000).toStringAsFixed(1)}s',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: TextButton(
                  onPressed: () => _openTrimDialog(activeMedia),
                  child: const Text('Set Trim'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _fileNameController,
                decoration: InputDecoration(
                  labelText: 'Output File Name',
                  suffixText: '.${activeFormat.extension}',
                ),
              ),
            ],

            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Audio Processing Studio (EQ, Denoise, Channels)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: Text(
                _processing.hasAnyProcessing
                    ? 'Active filters enabled (re-encoding)'
                    : 'Optional: 10-band EQ, Bass/Treble, Noise Reduction, Fades',
                style: const TextStyle(fontSize: 12),
              ),
              children: [
                const SizedBox(height: 8),
                AudioProcessingPanel(
                  config: _processing,
                  onChanged: (c) => setState(() => _processing = c),
                  fadeInSec: _fadeInSec,
                  fadeOutSec: _fadeOutSec,
                  onFadeInChanged: (v) => setState(() => _fadeInSec = v),
                  onFadeOutChanged: (v) => setState(() => _fadeOutSec = v),
                  removeSilence: _removeSilence,
                  onRemoveSilenceChanged: (v) => setState(() => _removeSilence = v),
                ),
              ],
            ),

            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Metadata & Album Artwork', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: const Text('ID3, Vorbis Comments & MP4 tags', style: TextStyle(fontSize: 12)),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Preserve source container metadata'),
                  value: _preserveMetadata,
                  onChanged: (v) => setState(() => _preserveMetadata = v),
                ),
                if (_files.length == 1) ...[
                  TextField(controller: _titleController, decoration: const InputDecoration(labelText: 'Title')),
                  const SizedBox(height: 8),
                  TextField(controller: _artistController, decoration: const InputDecoration(labelText: 'Artist')),
                  const SizedBox(height: 8),
                  TextField(controller: _albumController, decoration: const InputDecoration(labelText: 'Album')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: _genreController, decoration: const InputDecoration(labelText: 'Genre'))),
                      const SizedBox(width: 10),
                      SizedBox(width: 90, child: TextField(controller: _yearController, decoration: const InputDecoration(labelText: 'Year'))),
                      const SizedBox(width: 10),
                      SizedBox(width: 80, child: TextField(controller: _trackController, decoration: const InputDecoration(labelText: 'Track'))),
                    ],
                  ),
                  if (activeFormat.supportsArtwork) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _pickArtwork,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(_artworkPath == null ? 'Select Cover Artwork' : p.basename(_artworkPath!)),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
              ],
            ),

            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _enqueueAll,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(
                _files.length == 1
                    ? 'Convert to ${activeFormat.extension.toUpperCase()}'
                    : 'Enqueue Batch (${_files.where((f) => !f.isCorrupted && f.hasAudio).length} files)',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildSafePreviewCard(ThemeData theme, MediaFile media) {
    final asset = _assetsByPath[media.path] ?? MediaAsset.fromMediaFile(media);
    final thumbPath = asset.thumbnailPath ?? media.thumbnailPath;
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (media.hasVideo)
            InkWell(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => VideoPlayerScreen(
                      playlist: [asset],
                      onEditAudio: (a) => widget.onOpenInEditor?.call(a.executableInputRef),
                    ),
                  ),
                );
              },
              child: SizedBox(
                height: 168,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (thumbPath != null && File(thumbPath).existsSync())
                      Image.file(File(thumbPath), fit: BoxFit.cover)
                    else
                      Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.movie_rounded,
                          size: 54,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.08),
                            Colors.black.withValues(alpha: 0.55),
                          ],
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.play_arrow_rounded, color: Colors.white),
                            SizedBox(width: 6),
                            Text(
                              'Play in Video Player',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${media.resolutionString}${asset.subtitleTracks.isNotEmpty ? ' • ${asset.subtitleTracks.length} sub' : ''}',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          media.formattedDuration,
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${media.primaryAudioTrack?.codec.toUpperCase() ?? 'AUDIO'} • '
                    '${media.primaryAudioTrack?.sampleRate ?? 0} Hz • '
                    '${media.primaryAudioTrack?.channels ?? 0} ch',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MediaDetailsScreen(
                          asset: asset,
                          onEditAudio: () {
                            Navigator.of(context).pop();
                            widget.onOpenInEditor?.call(asset.executableInputRef);
                          },
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.info_outline_rounded, size: 16),
                  label: const Text('Details'),
                ),
                TextButton.icon(
                  onPressed: () => widget.onOpenInEditor?.call(media.path),
                  icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                  label: const Text('Waveform Edit'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
