import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../models/conversion_config.dart';
import '../models/media_asset.dart';
import '../services/ai_audio_service.dart';
import '../services/ai_model_manager.dart';
import '../services/media_repository.dart';
import '../services/storage_service.dart';

class AiStudioScreen extends StatefulWidget {
  final MediaAsset? initialAsset;

  const AiStudioScreen({super.key, this.initialAsset});

  static Future<void> open(BuildContext context, {MediaAsset? initialAsset}) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiStudioScreen(initialAsset: initialAsset),
      ),
    );
  }

  @override
  State<AiStudioScreen> createState() => _AiStudioScreenState();
}

class _AiStudioScreenState extends State<AiStudioScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AiModelManager _modelManager = AiModelManager();
  final AiAudioService _aiService = AiAudioService();
  final AudioPlayer _abPlayer = AudioPlayer();

  MediaAsset? _selectedAsset;
  AiNoisePreset _noisePreset = AiNoisePreset.backgroundNoise;
  AiEnhancementStyle _voiceStyle = AiEnhancementStyle.studioVoice;
  double _strength = 0.75;
  bool _voiceClarity = true;
  bool _loudnessNormalize = true;
  bool _trimSilence = false;
  bool _declick = false;
  AudioFormat _outputFormat = AudioFormat.m4a;

  bool _isProcessing = false;
  AiProcessingResult? _lastResult;
  bool _previewingEnhanced = true;
  bool _isPreviewPlaying = false;
  int _modelStorageBytes = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _selectedAsset = widget.initialAsset ?? MediaRepository().activeAsset;
    _modelManager.init().then((_) => _refreshStorage());
    _modelManager.addListener(_onModelsChanged);
    _abPlayer.playerStateStream.listen((st) {
      if (mounted) {
        setState(() {
          _isPreviewPlaying =
              st.playing && st.processingState != ProcessingState.completed;
        });
      }
    });
  }

  @override
  void dispose() {
    _modelManager.removeListener(_onModelsChanged);
    _abPlayer.dispose();
    _tabController.dispose();
    super.dispose();
  }

  void _onModelsChanged() {
    _refreshStorage();
    if (mounted) setState(() {});
  }

  Future<void> _refreshStorage() async {
    final bytes = await _modelManager.totalStorageUsedBytes();
    if (mounted) setState(() => _modelStorageBytes = bytes);
  }

  Future<void> _pickSourceAsset() async {
    final repo = MediaRepository();
    final all = [...repo.audios, ...repo.videos];
    if (all.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Import audio or video into the Library first.')),
      );
      return;
    }
    final picked = await showModalBottomSheet<MediaAsset>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView.builder(
        itemCount: all.length,
        itemBuilder: (c, idx) {
          final a = all[idx];
          return ListTile(
            leading: Icon(a.isVideo ? Icons.movie_outlined : Icons.music_note_rounded),
            title: Text(a.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${a.isVideo ? "VIDEO" : "AUDIO"} • ${a.formattedDuration} • ${a.formattedSize}'),
            onTap: () => Navigator.of(ctx).pop(a),
          );
        },
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedAsset = picked;
        _lastResult = null;
      });
    }
  }

  Future<void> _runEnhancement() async {
    final src = _selectedAsset;
    if (src == null) {
      await _pickSourceAsset();
      return;
    }
    await _abPlayer.stop();
    setState(() {
      _isProcessing = true;
      _lastResult = null;
    });

    final res = await _aiService.process(
      AiProcessingRequest(
        source: src,
        noisePreset: _noisePreset,
        voiceStyle: _voiceStyle,
        strength: _strength,
        voiceClarity: _voiceClarity,
        loudnessNormalize: _loudnessNormalize,
        trimSilence: _trimSilence,
        declick: _declick,
        outputFormat: _outputFormat,
      ),
    );

    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _lastResult = res;
      _previewingEnhanced = true;
    });

    if (!res.success && res.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage!)),
      );
    }
  }

  Future<void> _toggleAbPreview(bool enhanced) async {
    final src = _selectedAsset;
    final res = _lastResult;
    if (src == null) return;
    final targetPath = enhanced && res?.outputPath != null
        ? res!.outputPath!
        : src.executableInputRef;

    if (_isPreviewPlaying && _previewingEnhanced == enhanced) {
      await _abPlayer.pause();
      return;
    }
    setState(() => _previewingEnhanced = enhanced);
    try {
      if (targetPath.startsWith('content://')) {
        await _abPlayer.setAudioSource(AudioSource.uri(Uri.parse(targetPath)));
      } else {
        await _abPlayer.setFilePath(targetPath);
      }
      await _abPlayer.play();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Preview failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Audio Enhancement Studio'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.auto_fix_high_rounded, size: 18), text: 'Enhance'),
            Tab(icon: Icon(Icons.download_for_offline_outlined, size: 18), text: 'Model Manager'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildEnhanceTab(theme),
          _buildModelManagerTab(theme),
        ],
      ),
    );
  }

  Widget _buildEnhanceTab(ThemeData theme) {
    final src = _selectedAsset;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
      children: [
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          child: ListTile(
            leading: Icon(
              src?.isVideo == true ? Icons.movie_outlined : Icons.graphic_eq_rounded,
              color: theme.colorScheme.primary,
            ),
            title: Text(
              src?.displayName ?? 'Select audio or video source',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              src == null
                  ? 'Original file is preserved; enhanced output saves as a new Library asset.'
                  : '${src.formattedDuration} • ${src.formattedSize} • ${src.audioCodec ?? "audio"}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: FilledButton.tonal(
              onPressed: _isProcessing ? null : _pickSourceAsset,
              child: Text(src == null ? 'Select' : 'Change'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Noise Removal',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _noiseChip('Off', AiNoisePreset.none),
            _noiseChip('Background Noise', AiNoisePreset.backgroundNoise),
            _noiseChip('Fan Noise', AiNoisePreset.fanNoise),
            _noiseChip('Hiss Reduction', AiNoisePreset.hissReduction),
            _noiseChip('50/60 Hz Hum', AiNoisePreset.hum5060Hz),
            _noiseChip('Voice Denoise', AiNoisePreset.voiceDenoise),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Voice Style (Real DSP Filter Chain)',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _styleChip('Off', AiEnhancementStyle.none),
            _styleChip('Studio Voice', AiEnhancementStyle.studioVoice),
            _styleChip('Podcast Voice', AiEnhancementStyle.podcastVoice),
            _styleChip('Clear Speech', AiEnhancementStyle.clearSpeech),
            _styleChip('Natural Voice', AiEnhancementStyle.naturalVoice),
            _styleChip('Warm Voice', AiEnhancementStyle.warmVoice),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Text('Denoise Strength', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('${(_strength * 100).round()}%', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ],
        ),
        Slider(
          value: _strength,
          onChanged: _isProcessing ? null : (v) => setState(() => _strength = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Voice Clarity Presence (+3.2 kHz)'),
          value: _voiceClarity,
          onChanged: _isProcessing ? null : (v) => setState(() => _voiceClarity = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Loudness Normalization (-16 LUFS)'),
          value: _loudnessNormalize,
          onChanged: _isProcessing ? null : (v) => setState(() => _loudnessNormalize = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Trim Leading/Trailing Silence'),
          value: _trimSilence,
          onChanged: _isProcessing ? null : (v) => setState(() => _trimSilence = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Click & Pop Reduction'),
          value: _declick,
          onChanged: _isProcessing ? null : (v) => setState(() => _declick = v),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const Text('Export Format:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(width: 10),
            DropdownButton<AudioFormat>(
              value: _outputFormat,
              items: const [
                DropdownMenuItem(value: AudioFormat.m4a, child: Text('M4A (AAC)')),
                DropdownMenuItem(value: AudioFormat.mp3, child: Text('MP3')),
                DropdownMenuItem(value: AudioFormat.wav, child: Text('WAV (Lossless)')),
                DropdownMenuItem(value: AudioFormat.flac, child: Text('FLAC (Lossless)')),
              ],
              onChanged: _isProcessing
                  ? null
                  : (v) {
                      if (v != null) setState(() => _outputFormat = v);
                    },
            ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _isProcessing ? null : _runEnhancement,
          icon: _isProcessing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_fix_high_rounded),
          label: Text(_isProcessing ? 'Enhancing Audio...' : 'Enhance & Export New File'),
        ),
        const SizedBox(height: 10),
        Text(
          'Note: Speech enhancement models target voice clarity and stationary noise (fan/hiss/hum). '
          'They do not separate overlapping speakers or complex music.',
          style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
        ),
        if (_lastResult != null && _lastResult!.success) ...[
          const SizedBox(height: 16),
          Card(
            elevation: 0,
            color: theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enhanced Ready (${_lastResult!.elapsedMs} ms)',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  Text(
                    '${_lastResult!.pipelineUsed} • Saved to Audio Library',
                    style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _toggleAbPreview(false),
                          icon: Icon(
                            _isPreviewPlaying && !_previewingEnhanced
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 18,
                          ),
                          label: const Text('A: Original'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _toggleAbPreview(true),
                          icon: Icon(
                            _isPreviewPlaying && _previewingEnhanced
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 18,
                          ),
                          label: const Text('B: Enhanced'),
                        ),
                      ),
                    ],
                  ),
                  if (_lastResult!.beforePeaks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text('Before Waveform', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    _SimpleWaveformStrip(
                      peaks: _lastResult!.beforePeaks,
                      color: theme.colorScheme.outline,
                    ),
                  ],
                  if (_lastResult!.afterPeaks.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text('After Waveform', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    _SimpleWaveformStrip(
                      peaks: _lastResult!.afterPeaks,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _noiseChip(String label, AiNoisePreset preset) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: _noisePreset == preset,
      onSelected: _isProcessing ? null : (_) => setState(() => _noisePreset = preset),
    );
  }

  Widget _styleChip(String label, AiEnhancementStyle style) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: _voiceStyle == style,
      onSelected: _isProcessing ? null : (_) => setState(() => _voiceStyle = style),
    );
  }

  Widget _buildModelManagerTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
      children: [
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Offline AI & DSP Runtime',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  _modelManager.hardwareAccelerationSummary,
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Text(
                  'Downloaded model storage: ${StorageService.formatBytes(_modelStorageBytes)}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ...AiModelManager.catalog.map((desc) {
          final st = _modelManager.stateFor(desc.id);
          return Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          desc.name,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                      ),
                      Chip(
                        label: Text(
                          desc.formattedSize,
                          style: const TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  Text(
                    'v${desc.version} • ${desc.license}',
                    style: TextStyle(fontSize: 11, color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc.compatibilityNote,
                    style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                  ),
                  if (st.status == AiModelStatus.downloading || st.status == AiModelStatus.paused) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: st.progress),
                    const SizedBox(height: 4),
                    Text(
                      '${(st.progress * 100).toStringAsFixed(0)}% (${StorageService.formatBytes(st.downloadedBytes)})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                  if (st.status == AiModelStatus.error && st.errorMessage != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      st.errorMessage!,
                      style: TextStyle(fontSize: 11, color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (desc.isBuiltIn)
                        const Text('Ready Offline', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))
                      else if (st.status == AiModelStatus.installed) ...[
                        const Icon(Icons.verified_rounded, size: 16, color: Colors.green),
                        const SizedBox(width: 4),
                        const Expanded(
                          child: Text('Installed & Verified', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                        TextButton.icon(
                          onPressed: () => _modelManager.deleteModel(desc.id),
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          label: const Text('Delete'),
                        ),
                      ] else if (st.status == AiModelStatus.downloading) ...[
                        OutlinedButton.icon(
                          onPressed: () => _modelManager.pauseDownload(desc.id),
                          icon: const Icon(Icons.pause_rounded, size: 18),
                          label: const Text('Pause'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => _modelManager.cancelDownload(desc.id),
                          child: const Text('Cancel'),
                        ),
                      ] else ...[
                        FilledButton.tonalIcon(
                          onPressed: () => _modelManager.downloadModel(desc.id),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: Text(st.status == AiModelStatus.paused ? 'Resume' : 'Download'),
                        ),
                        if (st.status == AiModelStatus.paused) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => _modelManager.cancelDownload(desc.id),
                            child: const Text('Cancel'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _SimpleWaveformStrip extends StatelessWidget {
  final List<double> peaks;
  final Color color;

  const _SimpleWaveformStrip({required this.peaks, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      width: double.infinity,
      child: CustomPaint(painter: _WaveformStripPainter(peaks: peaks, color: color)),
    );
  }
}

class _WaveformStripPainter extends CustomPainter {
  final List<double> peaks;
  final Color color;

  const _WaveformStripPainter({required this.peaks, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final midY = size.height / 2;
    final step = size.width / peaks.length;
    for (int i = 0; i < peaks.length; i++) {
      final x = i * step + step / 2;
      final h = (peaks[i].clamp(0.04, 1.0) * size.height) * 0.45;
      canvas.drawLine(Offset(x, midY - h), Offset(x, midY + h), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformStripPainter old) =>
      old.peaks != peaks || old.color != color;
}
