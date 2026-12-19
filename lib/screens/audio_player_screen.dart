import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../models/media_asset.dart';
import '../services/audio_player_service.dart';
import '../services/waveform_service.dart';
import '../utils/app_transitions.dart';
import '../widgets/audio_visualizer_widget.dart';
import 'media_details_screen.dart';

class AudioPlayerScreen extends StatefulWidget {
  final String filePath;
  final MediaAsset? asset;

  const AudioPlayerScreen({
    super.key,
    required this.filePath,
    this.asset,
  });

  static bool _isModalOpen = false;

  /// Opens the shared audio player as a non-stacking modal sheet so pressing
  /// back or dragging down returns cleanly to the previous screen while audio
  /// continues playing in the persistent mini player.
  static Future<void> open(
    BuildContext context, {
    required String filePath,
    MediaAsset? asset,
  }) async {
    if (_isModalOpen) return;
    _isModalOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: AudioPlayerScreen(filePath: filePath, asset: asset),
        ),
      );
    } finally {
      _isModalOpen = false;
    }
  }

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  static const List<double> _speedOptions = [
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  final AudioPlayerService _audioService = AudioPlayerService();
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _speed = 1.0;
  double _volume = 1.0;
  bool _muted = false;

  List<double> _peaks = const [];
  bool _loadingWaveform = true;
  String? _loadedPeakRef;

  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;

  @override
  void initState() {
    super.initState();
    _initAudio();
  }

  Future<void> _initAudio() async {
    await _audioService.init();

    final curPath = _audioService.currentFilePath;
    if (widget.asset != null &&
        _audioService.currentAsset?.id != widget.asset!.id) {
      await _audioService.playAsset(widget.asset!);
    } else if (curPath != widget.filePath &&
        _audioService.currentAsset?.contentUri != widget.filePath) {
      await _audioService.playSingleFile(widget.filePath);
    }

    _playerStateSub = _audioService.player.playerStateStream.listen((state) {
      if (!mounted) return;
      final activeRef =
          _audioService.currentAsset?.executableInputRef ?? _audioService.currentFilePath;
      if (activeRef != null && activeRef != _loadedPeakRef) {
        _loadRealWaveform(activeRef);
      }
      setState(() {
        _isPlaying = state.playing;
      });
    });

    _posSub = _audioService.player.positionStream.listen((pos) {
      if (mounted) setState(() => _position = pos);
    });

    _durSub = _audioService.player.durationStream.listen((dur) {
      if (mounted && dur != null) setState(() => _duration = dur);
    });

    if (mounted) {
      setState(() {
        _isPlaying = _audioService.player.playing;
        _duration = _audioService.player.duration ?? Duration.zero;
        _speed = _audioService.playbackSpeed;
        _volume = _audioService.volume;
      });
    }

    final targetRef =
        _audioService.currentAsset?.executableInputRef ??
        _audioService.currentFilePath ??
        widget.filePath;
    await _loadRealWaveform(targetRef);
  }

  Future<void> _loadRealWaveform(String ref) async {
    _loadedPeakRef = ref;
    if (mounted) setState(() => _loadingWaveform = true);
    final res = await WaveformService().extractWaveform(ref, targetSampleCount: 56);
    if (!mounted) return;
    setState(() {
      _peaks = res.isAuthentic ? res.peaks : const [];
      _loadingWaveform = false;
    });
  }

  @override
  void dispose() {
    _playerStateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _shareCurrent() async {
    final path = _audioService.currentAsset?.filePath ??
        _audioService.currentFilePath ??
        widget.filePath;
    if (!path.startsWith('content://') && await File(path).exists()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Share supported for local exported audio files.')),
      );
    }
  }

  void _openDetails() {
    final asset = _audioService.currentAsset ?? widget.asset;
    if (asset == null) return;
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(MediaDetailsScreen(asset: asset)),
    );
  }

  void _openQueueSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: StatefulBuilder(
          builder: (ctx, setSheet) {
            final queue = _audioService.queueAssets;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Playback Queue (${queue.length})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await _audioService.stop();
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: const Text('Stop'),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: queue.length,
                    itemBuilder: (_, idx) {
                      final item = queue[idx];
                      final isCur = idx == _audioService.currentIndex;
                      return ListTile(
                        selected: isCur,
                        leading: Icon(
                          isCur ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                        ),
                        title: Text(
                          item.titleOrFileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isCur ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          '${item.formattedDuration} • ${item.extension.replaceAll('.', '').toUpperCase()}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: queue.length > 1
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () async {
                                  await _audioService.removeFromQueue(idx);
                                  setSheet(() {});
                                  if (mounted) setState(() {});
                                },
                              )
                            : null,
                        onTap: () async {
                          await _audioService.playTrackAtIndex(idx);
                          setSheet(() {});
                          if (mounted) setState(() {});
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _scrubFromWaveformOffset(double dx, double width) {
    if (width <= 0 || _duration.inMilliseconds <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    _audioService.seek(
      Duration(milliseconds: (_duration.inMilliseconds * ratio).round()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeAsset = _audioService.currentAsset ?? widget.asset;
    final activePath = _audioService.currentFilePath ?? widget.filePath;
    final title = activeAsset?.titleOrFileName ?? p.basenameWithoutExtension(activePath);
    final artist = activeAsset?.embeddedTags.artist;
    final album = activeAsset?.embeddedTags.album;
    final artPath = activeAsset?.artworkPath ?? activeAsset?.thumbnailPath;
    final ext = (activeAsset?.extension ?? p.extension(activePath))
        .replaceAll('.', '')
        .toUpperCase();

    final maxMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final posMs = _position.inMilliseconds.clamp(0, maxMs);
    final progress = (posMs / maxMs).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Audio Player'),
        actions: [
          IconButton(
            tooltip: 'Playback Queue',
            icon: const Icon(Icons.queue_music_rounded),
            onPressed: _openQueueSheet,
          ),
          if (activeAsset != null)
            IconButton(
              tooltip: 'Audio Details',
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: _openDetails,
            ),
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: _shareCurrent,
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          child: Column(
            children: [
              // Artwork & Interactive Seekable Waveform Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 112,
                        height: 112,
                        color: theme.colorScheme.primaryContainer,
                        child: artPath != null && File(artPath).existsSync()
                            ? Image.file(File(artPath), fit: BoxFit.cover)
                            : Icon(
                                Icons.music_note_rounded,
                                size: 48,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (ctx, constraints) {
                        return GestureDetector(
                          onTapDown: (d) => _scrubFromWaveformOffset(
                            d.localPosition.dx,
                            constraints.maxWidth,
                          ),
                          onHorizontalDragUpdate: (d) => _scrubFromWaveformOffset(
                            d.localPosition.dx,
                            constraints.maxWidth,
                          ),
                          child: AudioVisualizerWidget(
                            isPlaying: _isPlaying,
                            peaks: _peaks,
                            progress: progress,
                            isLoading: _loadingWaveform,
                            barCount: 52,
                            height: 64,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              if (artist != null && artist.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  album != null && album.isNotEmpty ? '$artist • $album' : artist,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '$ext'
                '${activeAsset?.audioBitrateKbps != null && activeAsset!.audioBitrateKbps! > 0 ? ' • ${activeAsset.audioBitrateKbps} kbps' : ''}'
                '${activeAsset?.sampleRateHz != null && activeAsset!.sampleRateHz! > 0 ? ' • ${activeAsset.sampleRateHz} Hz' : ''}'
                ' • ${_audioService.queueAssets.length} in queue',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),

              Slider(
                value: posMs.toDouble(),
                min: 0,
                max: maxMs.toDouble(),
                onChanged: (v) => _audioService.seek(Duration(milliseconds: v.round())),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatDuration(_position),
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                    ),
                    Text(
                      _formatDuration(_duration),
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      tooltip: 'Shuffle',
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: _audioService.isShuffle ? theme.colorScheme.primary : null,
                      ),
                      onPressed: () {
                        _audioService.toggleShuffle();
                        setState(() {});
                      },
                    ),
                    IconButton(
                      tooltip: 'Previous Track',
                      icon: const Icon(Icons.skip_previous_rounded, size: 32),
                      onPressed: _audioService.queueAssets.length > 1
                          ? _audioService.previousTrack
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Rewind 10s',
                      icon: const Icon(Icons.replay_10_rounded),
                      onPressed: () => _audioService.seekRelative(-10),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(18),
                      ),
                      onPressed: () =>
                          _isPlaying ? _audioService.pause() : _audioService.play(),
                      child: Icon(
                        _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        size: 34,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Forward 10s',
                      icon: const Icon(Icons.forward_10_rounded),
                      onPressed: () => _audioService.seekRelative(10),
                    ),
                    IconButton(
                      tooltip: 'Next Track',
                      icon: const Icon(Icons.skip_next_rounded, size: 32),
                      onPressed: _audioService.queueAssets.length > 1
                          ? _audioService.nextTrack
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Repeat Mode',
                      icon: Icon(
                        _audioService.repeatMode == AudioRepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: _audioService.repeatMode != AudioRepeatMode.off
                            ? theme.colorScheme.primary
                            : null,
                      ),
                      onPressed: () {
                        _audioService.toggleRepeatMode();
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Volume Control Row
              Row(
                children: [
                  IconButton(
                    icon: Icon(
                      _muted || _volume == 0.0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                    onPressed: () async {
                      setState(() => _muted = !_muted);
                      await _audioService.setVolume(_muted ? 0.0 : _volume);
                    },
                  ),
                  Expanded(
                    child: Slider(
                      value: _muted ? 0.0 : _volume,
                      min: 0.0,
                      max: 1.0,
                      onChanged: (v) async {
                        setState(() {
                          _volume = v;
                          _muted = v == 0.0;
                        });
                        await _audioService.setVolume(v);
                      },
                    ),
                  ),
                  Text(
                    '${((_muted ? 0.0 : _volume) * 100).round()}%',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),

              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: _speedOptions.map((spd) {
                  return ChoiceChip(
                    label: Text('${spd}x', style: const TextStyle(fontSize: 11)),
                    selected: (_speed - spd).abs() < 0.05,
                    onSelected: (_) async {
                      await _audioService.setSpeed(spd);
                      if (mounted) setState(() => _speed = spd);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
