import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import '../models/media_asset.dart';
import 'database_service.dart';
import 'media_repository.dart';
import 'media_storage_bridge.dart';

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
    required String id,
    required String title,
    String? artist,
    String? album,
    String? artworkPath,
    Duration? duration,
  }) {
    Uri? artUri;
    if (artworkPath != null && artworkPath.isNotEmpty && File(artworkPath).existsSync()) {
      artUri = Uri.file(artworkPath);
    }
    mediaItem.add(
      MediaItem(
        id: id,
        album: (album != null && album.isNotEmpty) ? album : 'V2A Audio Library',
        title: title,
        artist: (artist != null && artist.isNotEmpty) ? artist : 'Audio Track',
        duration: duration,
        artUri: artUri,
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

  final List<MediaAsset> _queueAssets = [];
  List<MediaAsset> get queueAssets => List.unmodifiable(_queueAssets);

  List<String> get playlist =>
      _queueAssets.map((a) => a.filePath ?? a.contentUri).toList(growable: false);

  int _currentIndex = -1;
  int get currentIndex => _currentIndex;

  MediaAsset? get currentAsset =>
      (_currentIndex >= 0 && _currentIndex < _queueAssets.length)
          ? _queueAssets[_currentIndex]
          : null;

  String? get currentFilePath {
    final asset = currentAsset;
    if (asset == null) return null;
    return (asset.filePath != null && asset.filePath!.isNotEmpty)
        ? asset.filePath
        : asset.contentUri;
  }

  AudioRepeatMode _repeatMode = AudioRepeatMode.off;
  AudioRepeatMode get repeatMode => _repeatMode;

  bool _isShuffle = false;
  bool get isShuffle => _isShuffle;

  double _playbackSpeed = 1.0;
  double get playbackSpeed => _playbackSpeed;

  double _userVolume = 1.0;
  double get volume => _userVolume;

  bool _pausedByInterruption = false;
  bool _isInitialized = false;
  DateTime _lastPosSave = DateTime.fromMillisecondsSinceEpoch(0);

  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;

  Future<void> init() async {
    if (_isInitialized) return;

    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      _interruptionSub = session.interruptionEventStream.listen((event) {
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume((_userVolume * 0.35).clamp(0.0, 1.0));
              break;
            case AudioInterruptionType.pause:
              _pausedByInterruption = _player.playing;
              _player.pause();
              break;
            case AudioInterruptionType.unknown:
              _pausedByInterruption = false;
              _player.pause();
              break;
          }
        } else {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume(_userVolume);
              break;
            case AudioInterruptionType.pause:
              if (_pausedByInterruption) {
                _pausedByInterruption = false;
                _player.setVolume(_userVolume);
                _player.play();
              }
              break;
            case AudioInterruptionType.unknown:
              _pausedByInterruption = false;
              break;
          }
        }
      });

      _noisySub = session.becomingNoisyEventStream.listen((_) {
        _pausedByInterruption = false;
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

    _posSub = _player.positionStream.listen((pos) {
      final asset = currentAsset;
      if (asset != null && _player.playing && pos.inMilliseconds > 0) {
        final now = DateTime.now();
        if (now.difference(_lastPosSave).inSeconds >= 5) {
          _lastPosSave = now;
          unawaited(
            MediaRepository().updatePlaybackPosition(asset.id, pos.inMilliseconds),
          );
        }
      }
    });

    _isInitialized = true;
  }

  Future<bool> setAssetQueue(
    List<MediaAsset> assets, {
    int initialIndex = 0,
    bool resumeSavedPosition = false,
  }) async {
    await init();
    _queueAssets
      ..clear()
      ..addAll(assets);

    if (_queueAssets.isEmpty) {
      await _player.stop();
      _currentIndex = -1;
      notifyListeners();
      return false;
    }

    _currentIndex = initialIndex.clamp(0, _queueAssets.length - 1);
    return await playTrackAtIndex(
      _currentIndex,
      resumeSavedPosition: resumeSavedPosition,
    );
  }

  Future<bool> playAsset(MediaAsset asset, {bool resumeSavedPosition = false}) {
    return setAssetQueue(
      [asset],
      initialIndex: 0,
      resumeSavedPosition: resumeSavedPosition,
    );
  }

  Future<bool> setPlaylist(List<String> paths, {int initialIndex = 0}) async {
    final repo = MediaRepository();
    final assets = <MediaAsset>[];
    for (final raw in paths) {
      final existing = await DatabaseService().findMediaAssetByUriOrPath(raw);
      if (existing != null) {
        assets.add(existing);
      } else {
        final id = MediaAsset.computeCanonicalId(
          contentUri: raw,
          filePath: raw.startsWith('content://') ? null : raw,
        );
        final ext = p.extension(raw).toLowerCase();
        assets.add(
          MediaAsset(
            id: id,
            contentUri: raw,
            filePath: raw.startsWith('content://') ? null : raw,
            originalFileName: p.basename(raw),
            displayName: p.basename(raw),
            mimeType: 'audio/${ext.replaceAll('.', '')}',
            extension: ext,
            category: MediaCategory.audio,
            importDate: DateTime.now(),
            modifiedAt: DateTime.now(),
          ),
        );
      }
    }
    if (assets.isNotEmpty) {
      await repo.setActiveAsset(assets[initialIndex.clamp(0, assets.length - 1)]);
    }
    return setAssetQueue(assets, initialIndex: initialIndex);
  }

  Future<bool> playSingleFile(String path) async {
    return await setPlaylist([path], initialIndex: 0);
  }

  Future<bool> playTrackAtIndex(
    int index, {
    bool resumeSavedPosition = false,
  }) async {
    if (index < 0 || index >= _queueAssets.length) return false;
    final asset = _queueAssets[index];
    final uriOrPath = asset.playbackUri;

    final avail = await MediaStorageBridge().checkUriAvailability(uriOrPath);
    if (avail != MediaAvailability.available) {
      debugPrint('[AudioPlayerService] Media unavailable ($avail): $uriOrPath');
      return false;
    }

    try {
      await init();
      _currentIndex = index;
      _pausedByInterruption = false;

      Duration? duration;
      if (uriOrPath.startsWith('content://') || uriOrPath.startsWith('file://')) {
        duration = await _player.setAudioSource(AudioSource.uri(Uri.parse(uriOrPath)));
      } else {
        duration = await _player.setFilePath(uriOrPath);
      }

      final tags = asset.embeddedTags;
      final title = (tags.title?.trim().isNotEmpty ?? false)
          ? tags.title!.trim()
          : p.basenameWithoutExtension(asset.displayName);

      _audioHandler?.updateCurrentMedia(
        id: uriOrPath,
        title: title,
        artist: tags.artist,
        album: tags.album,
        artworkPath: asset.artworkPath ?? asset.thumbnailPath,
        duration: duration ?? (asset.durationMs > 0 ? asset.duration : null),
      );

      await _player.setSpeed(_playbackSpeed);
      await _player.setVolume(_userVolume);

      if (resumeSavedPosition &&
          asset.lastPlaybackPositionMs > 3000 &&
          (duration == null ||
              asset.lastPlaybackPositionMs < duration.inMilliseconds - 2000)) {
        await _player.seek(Duration(milliseconds: asset.lastPlaybackPositionMs));
      }

      unawaited(DatabaseService().recordPlayback(
        filePath: asset.filePath ?? asset.contentUri,
        title: title,
        durationMs: duration?.inMilliseconds ?? asset.durationMs,
      ));

      await _player.play();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[AudioPlayerService] Error playing $uriOrPath: $e');
      return false;
    }
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _queueAssets.length) return;
    final removingCurrent = index == _currentIndex;
    _queueAssets.removeAt(index);
    if (_queueAssets.isEmpty) {
      _currentIndex = -1;
      await stop();
      return;
    }
    if (removingCurrent) {
      final nextIdx = index.clamp(0, _queueAssets.length - 1);
      await playTrackAtIndex(nextIdx);
    } else if (index < _currentIndex) {
      _currentIndex--;
      notifyListeners();
    } else {
      notifyListeners();
    }
  }

  Future<void> play() async {
    _pausedByInterruption = false;
    if (_audioHandler != null) {
      await _audioHandler!.play();
    } else {
      await _player.play();
    }
  }

  Future<void> pause() async {
    _pausedByInterruption = false;
    final asset = currentAsset;
    if (asset != null) {
      unawaited(
        MediaRepository().updatePlaybackPosition(
          asset.id,
          _player.position.inMilliseconds,
        ),
      );
    }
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
    } else if (total > Duration.zero && target > total) {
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
    _userVolume = volume.clamp(0.0, 1.0);
    await _player.setVolume(_userVolume);
    notifyListeners();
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
    if (_queueAssets.isEmpty) return;
    if (_isShuffle && _queueAssets.length > 1) {
      var randomIndex =
          DateTime.now().microsecondsSinceEpoch % _queueAssets.length;
      if (randomIndex == _currentIndex) {
        randomIndex = (randomIndex + 1) % _queueAssets.length;
      }
      await playTrackAtIndex(randomIndex);
    } else if (_currentIndex + 1 < _queueAssets.length) {
      await playTrackAtIndex(_currentIndex + 1);
    } else if (_repeatMode == AudioRepeatMode.all) {
      await playTrackAtIndex(0);
    }
  }

  Future<void> previousTrack() async {
    if (_queueAssets.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await seek(Duration.zero);
    } else if (_currentIndex > 0) {
      await playTrackAtIndex(_currentIndex - 1);
    } else if (_repeatMode == AudioRepeatMode.all) {
      await playTrackAtIndex(_queueAssets.length - 1);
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
    _pausedByInterruption = false;
    final asset = currentAsset;
    if (asset != null) {
      unawaited(
        MediaRepository().updatePlaybackPosition(
          asset.id,
          _player.position.inMilliseconds,
        ),
      );
    }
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
    _posSub?.cancel();
    _player.dispose();
    super.dispose();
  }
}
