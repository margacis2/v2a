import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../services/audio_player_service.dart';
import '../services/waveform_service.dart';
import '../widgets/audio_visualizer_widget.dart';

class AudioPlayerScreen extends StatefulWidget {
  final String filePath;

  const AudioPlayerScreen({super.key, required this.filePath});

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  final AudioPlayerService _audioService = AudioPlayerService();
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _speed = 1.0;

  List<double> _peaks = const [];
  bool _loadingWaveform = true;
  String? _loadedPeakPath;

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

    if (_audioService.currentFilePath != widget.filePath) {
      await _audioService.playSingleFile(widget.filePath);
    }

    _playerStateSub = _audioService.player.playerStateStream.listen((state) {
      if (!mounted) return;
      final activePath = _audioService.currentFilePath;
      if (activePath != null && activePath != _loadedPeakPath) {
        _loadRealWaveform(activePath);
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
      });
    }

    await _loadRealWaveform(_audioService.currentFilePath ?? widget.filePath);
  }

  Future<void> _loadRealWaveform(String path) async {
    _loadedPeakPath = path;
    if (mounted) setState(() => _loadingWaveform = true);
    final res = await WaveformService().extractWaveform(path, targetSampleCount: 48);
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
    final path = _audioService.currentFilePath ?? widget.filePath;
    if (await File(path).exists()) {
      await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activePath = _audioService.currentFilePath ?? widget.filePath;
    final fileName = p.basenameWithoutExtension(activePath);
    final ext = p.extension(activePath).replaceAll('.', '').toUpperCase();

    final maxMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final posMs = _position.inMilliseconds.clamp(0, maxMs);
    final progress = (posMs / maxMs).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Audio Player'),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_rounded),
            onPressed: _shareCurrent,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 36,
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(Icons.music_note_rounded, size: 36, color: theme.colorScheme.onPrimaryContainer),
                    ),
                    const SizedBox(height: 18),
                    AudioVisualizerWidget(
                      isPlaying: _isPlaying,
                      peaks: _peaks,
                      progress: progress,
                      isLoading: _loadingWaveform,
                      barCount: 44,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text(
                fileName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                '$ext • ${_audioService.playlist.length} track(s) in queue',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),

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
                    Text(_formatDuration(_position), style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                    Text(_formatDuration(_duration), style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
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
                    icon: const Icon(Icons.skip_previous_rounded, size: 32),
                    onPressed: _audioService.playlist.length > 1 ? _audioService.previousTrack : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.replay_10_rounded),
                    onPressed: () => _audioService.seekRelative(-10),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(18),
                    ),
                    onPressed: () => _isPlaying ? _audioService.pause() : _audioService.play(),
                    child: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 34),
                  ),
                  IconButton(
                    icon: const Icon(Icons.forward_10_rounded),
                    onPressed: () => _audioService.seekRelative(10),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, size: 32),
                    onPressed: _audioService.playlist.length > 1 ? _audioService.nextTrack : null,
                  ),
                  IconButton(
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
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [0.75, 1.0, 1.25, 1.5, 2.0].map((spd) {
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
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
