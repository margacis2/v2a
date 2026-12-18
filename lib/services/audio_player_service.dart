import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'database_service.dart';

enum AudioRepeatMode { off, one, all }

class _V2AAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer player;
  final Future<void> Function() onNextTrack;
  final Future<void> Function() onPreviousTrack;

  _V2AAudioHandler({
    required this.player,
    required this.onNextTrack,
    required this.onPreviousTrack,
  }) {
    player.playbackEventStream.map(_transformEvent).pipe(playbackState);
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    final playing = player.playing;
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.rewind,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.fastForward,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.playPause,
        MediaAction.stop,
      },
      androidCompactActionIndices: const [0, 2, 4],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: event.currentIndex,
    );
  }

  void updateCurrentMedia({
    required String path,
    required String title,
    String? artist,
    Duration? duration,
  }) {
    mediaItem.add(
      MediaItem(
        id: path,
        album: 'V2A Audio Studio',
        title: title,
        artist: artist ?? 'V2A Extracted Audio',
        duration: duration,
      ),
    );
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() => player.stop();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> skipToNext() => onNextTrack();

  @override
  Future<void> skipToPrevious() => onPreviousTrack();

  @override
  Future<void> fastForward() async {
    final total = player.duration ?? Duration.zero;
    final target = player.position + const Duration(seconds: 10);
    await player.seek(target > total ? total : target);
  }

  @override
  Future<void> rewind() async {
    final target = player.position - const Duration(seconds: 10);
    await player.seek(target < Duration.zero ? Duration.zero : target);
  }
}

class AudioPlayerService extends ChangeNotifier {
  static final AudioPlayerService _instance = AudioPlayerService._internal();
  factory AudioPlayerService() => _instance;
  AudioPlayerService._internal();

  final AudioPlayer _player = AudioPlayer();
  AudioPlayer get player => _player;

  _V2AAudioHandler? _audioHandler;

  final List<String> _playlist = [];
  List<String> get playlist => List.unmodifiable(_playlist);

  int _currentIndex = -1;
  int get currentIndex => _currentIndex;
  String? get currentFilePath =>
      (_currentIndex >= 0 && _currentIndex < _playlist.length)
          ? _playlist[_currentIndex]
          : null;

  AudioRepeatMode _repeatMode = AudioRepeatMode.off;
  AudioRepeatMode get repeatMode => _repeatMode;

  bool _isShuffle = false;
  bool get isShuffle => _isShuffle;

  double _playbackSpeed = 1.0;
  double get playbackSpeed => _playbackSpeed;

  bool _isInitialized = false;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;
  StreamSubscription<PlayerState>? _stateSub;

  Future<void> init() async {
    if (_isInitialized) return;

    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      _interruptionSub = session.interruptionEventStream.listen((event) {
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume(0.3);
              break;
            case AudioInterruptionType.pause:
            case AudioInterruptionType.unknown:
              _player.pause();
              break;
          }
        } else {
          if (event.type == AudioInterruptionType.duck) {
            _player.setVolume(1.0);
          }
        }
      });

      _noisySub = session.becomingNoisyEventStream.listen((_) {
        _player.pause();
      });
    } catch (e) {
      debugPrint('[AudioPlayerService] AudioSession init skipped: $e');
    }

    if (!kIsWeb && Platform.isAndroid && _audioHandler == null) {
      try {
        _audioHandler = await AudioService.init(
          builder: () => _V2AAudioHandler(
            player: _player,
            onNextTrack: nextTrack,
            onPreviousTrack: previousTrack,
          ),
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'com.v2a.converter.v2a.playback',
            androidNotificationChannelName: 'V2A Audio Playback',
            androidNotificationChannelDescription:
                'Background audio playback and lock screen controls',
            androidNotificationOngoing: true,
            androidStopForegroundOnPause: true,
          ),
        );
      } catch (e) {
        debugPrint('[AudioPlayerService] AudioService init fallback: $e');
      }
    }

    _stateSub = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _handleTrackEnded();
      }
      notifyListeners();
    });

    _isInitialized = true;
  }

  Future<bool> setPlaylist(List<String> paths, {int initialIndex = 0}) async {
    await init();
    _playlist.clear();
    _playlist.addAll(paths);

    if (_playlist.isEmpty) {
      await _player.stop();
      _currentIndex = -1;
      notifyListeners();
      return false;
    }

    _currentIndex = initialIndex.clamp(0, _playlist.length - 1);
    return await playTrackAtIndex(_currentIndex);
  }

  Future<bool> playSingleFile(String path) async {
    return await setPlaylist([path], initialIndex: 0);
  }

  Future<bool> playTrackAtIndex(int index) async {
    if (index < 0 || index >= _playlist.length) return false;
    final path = _playlist[index];
    final file = File(path);

    if (!await file.exists() || await file.length() == 0) {
      debugPrint('[AudioPlayerService] File does not exist or is empty: $path');
      return false;
    }

    try {
      await init();
      _currentIndex = index;
      final duration = await _player.setFilePath(path);
      final title = p.basenameWithoutExtension(path);

      _audioHandler?.updateCurrentMedia(
        path: path,
        title: title,
        duration: duration,
      );

      await _player.setSpeed(_playbackSpeed);
      unawaited(DatabaseService().recordPlayback(
        filePath: path,
        title: p.basename(path),
        durationMs: duration?.inMilliseconds ?? 0,
      ));
      await _player.play();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[AudioPlayerService] Error playing $path: $e');
      return false;
    }
  }

  Future<void> play() async {
    if (_audioHandler != null) {
      await _audioHandler!.play();
    } else {
      await _player.play();
    }
  }

  Future<void> pause() async {
    if (_audioHandler != null) {
      await _audioHandler!.pause();
    } else {
      await _player.pause();
    }
  }

  Future<void> seek(Duration position) async {
    if (_audioHandler != null) {
      await _audioHandler!.seek(position);
    } else {
      await _player.seek(position);
    }
  }

  Future<void> seekRelative(int seconds) async {
    final current = _player.position;
    final total = _player.duration ?? Duration.zero;
    final target = current + Duration(seconds: seconds);
    if (target < Duration.zero) {
      await seek(Duration.zero);
    } else if (target > total) {
      await seek(total);
    } else {
      await seek(target);
    }
  }

  Future<void> setSpeed(double speed) async {
    _playbackSpeed = speed;
    await _player.setSpeed(speed);
    notifyListeners();
  }

  Future<void> setVolume(double volume) async {
    await _player.setVolume(volume.clamp(0.0, 1.0));
  }

  void toggleRepeatMode() {
    switch (_repeatMode) {
      case AudioRepeatMode.off:
        _repeatMode = AudioRepeatMode.all;
        _player.setLoopMode(LoopMode.off);
        break;
      case AudioRepeatMode.all:
        _repeatMode = AudioRepeatMode.one;
        _player.setLoopMode(LoopMode.one);
        break;
      case AudioRepeatMode.one:
        _repeatMode = AudioRepeatMode.off;
        _player.setLoopMode(LoopMode.off);
        break;
    }
    notifyListeners();
  }

  void toggleShuffle() {
    _isShuffle = !_isShuffle;
    notifyListeners();
  }

  Future<void> nextTrack() async {
    if (_playlist.isEmpty) return;
    if (_isShuffle && _playlist.length > 1) {
      final randomIndex =
          DateTime.now().microsecondsSinceEpoch % _playlist.length;
      await playTrackAtIndex(randomIndex);
    } else if (_currentIndex + 1 < _playlist.length) {
      await playTrackAtIndex(_currentIndex + 1);
    } else if (_repeatMode == AudioRepeatMode.all) {
      await playTrackAtIndex(0);
    }
  }

  Future<void> previousTrack() async {
    if (_playlist.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await seek(Duration.zero);
    } else if (_currentIndex > 0) {
      await playTrackAtIndex(_currentIndex - 1);
    } else if (_repeatMode == AudioRepeatMode.all) {
      await playTrackAtIndex(_playlist.length - 1);
    }
  }

  void _handleTrackEnded() {
    if (_repeatMode == AudioRepeatMode.one) {
      _player.seek(Duration.zero);
      _player.play();
    } else {
      nextTrack();
    }
  }

  Future<void> stop() async {
    if (_audioHandler != null) {
      await _audioHandler!.stop();
    } else {
      await _player.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _interruptionSub?.cancel();
    _noisySub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    super.dispose();
  }
}
