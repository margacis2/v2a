import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import '../models/media_asset.dart';

enum VideoResizeMode {
  fit('Fit', 'fit'),
  fill('Fill', 'fill'),
  original('Original Size', 'original');

  final String label;
  final String wireValue;
  const VideoResizeMode(this.label, this.wireValue);
}

class NativeTrackDescriptor {
  final int groupIndex;
  final int trackIndex;
  final String id;
  final String label;
  final String language;
  final String codecs;
  final int channels;
  final int sampleRate;
  final int bitrate;
  final bool selected;
  final bool supported;

  const NativeTrackDescriptor({
    required this.groupIndex,
    required this.trackIndex,
    required this.id,
    this.label = '',
    this.language = 'und',
    this.codecs = '',
    this.channels = 0,
    this.sampleRate = 0,
    this.bitrate = 0,
    this.selected = false,
    this.supported = true,
  });

  String get displayName {
    final parts = <String>[];
    if (language.isNotEmpty && language != 'und') {
      parts.add(language.toUpperCase());
    }
    if (label.isNotEmpty) {
      parts.add(label);
    }
    if (codecs.isNotEmpty) {
      parts.add(codecs.toUpperCase());
    }
    if (channels > 0) {
      parts.add(channels == 1 ? 'Mono' : channels == 2 ? 'Stereo' : '${channels}ch');
    }
    if (parts.isEmpty) return 'Track ${trackIndex + 1}';
    return parts.join(' • ');
  }

  factory NativeTrackDescriptor.fromMap(Map<dynamic, dynamic> map) {
    return NativeTrackDescriptor(
      groupIndex: (map['groupIndex'] as num?)?.toInt() ?? 0,
      trackIndex: (map['trackIndex'] as num?)?.toInt() ?? 0,
      id: map['id']?.toString() ?? '',
      label: map['label']?.toString() ?? '',
      language: map['language']?.toString() ?? 'und',
      codecs: map['codecs']?.toString() ?? '',
      channels: (map['channels'] as num?)?.toInt() ?? 0,
      sampleRate: (map['sampleRate'] as num?)?.toInt() ?? 0,
      bitrate: (map['bitrate'] as num?)?.toInt() ?? 0,
      selected: map['selected'] == true,
      supported: map['supported'] != false,
    );
  }
}

class NativeVideoState {
  final bool isPlaying;
  final bool isBuffering;
  final bool isReady;
  final bool isEnded;
  final int positionMs;
  final int durationMs;
  final int videoWidth;
  final int videoHeight;
  final double speed;
  final double volume;
  final String? error;

  const NativeVideoState({
    this.isPlaying = false,
    this.isBuffering = false,
    this.isReady = false,
    this.isEnded = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.speed = 1.0,
    this.volume = 1.0,
    this.error,
  });

  double get aspectRatio {
    if (videoWidth > 0 && videoHeight > 0) {
      return videoWidth / videoHeight;
    }
    return 16 / 9;
  }
}

class NativeVideoController {
  MethodChannel? _methodChannel;
  StreamSubscription<dynamic>? _eventSub;
  VideoPlayerController? _fallbackController;

  final ValueNotifier<NativeVideoState> state =
      ValueNotifier<NativeVideoState>(const NativeVideoState());
  final ValueNotifier<List<NativeTrackDescriptor>> audioTracks =
      ValueNotifier<List<NativeTrackDescriptor>>(const []);
  final ValueNotifier<List<NativeTrackDescriptor>> subtitleTracks =
      ValueNotifier<List<NativeTrackDescriptor>>(const []);

  bool get _isAndroidNative => !kIsWeb && Platform.isAndroid;
  bool _disposed = false;
  Map<String, dynamic>? _pendingLoad;

  Future<void> _attachAndroidView(int viewId) async {
    if (_disposed) return;
    _methodChannel = MethodChannel('com.v2a.converter/native_video_player_$viewId');
    final eventChannel = EventChannel('com.v2a.converter/native_video_player_events_$viewId');

    _eventSub?.cancel();
    _eventSub = eventChannel.receiveBroadcastStream().listen((event) {
      if (_disposed || event is! Map) return;
      final kind = event['event']?.toString();
      if (kind == 'state') {
        state.value = NativeVideoState(
          isPlaying: event['isPlaying'] == true,
          isBuffering: event['isBuffering'] == true,
          isReady: event['isReady'] == true,
          isEnded: event['isEnded'] == true,
          positionMs: (event['positionMs'] as num?)?.toInt() ?? 0,
          durationMs: (event['durationMs'] as num?)?.toInt() ?? 0,
          videoWidth: (event['videoWidth'] as num?)?.toInt() ?? 0,
          videoHeight: (event['videoHeight'] as num?)?.toInt() ?? 0,
          speed: (event['speed'] as num?)?.toDouble() ?? 1.0,
          volume: (event['volume'] as num?)?.toDouble() ?? 1.0,
          error: event['error']?.toString(),
        );
      } else if (kind == 'tracks') {
        final rawAudio = event['audioTracks'] as List<dynamic>? ?? const [];
        final rawSubs = event['subtitleTracks'] as List<dynamic>? ?? const [];
        audioTracks.value = rawAudio
            .whereType<Map>()
            .map((m) => NativeTrackDescriptor.fromMap(m))
            .toList();
        subtitleTracks.value = rawSubs
            .whereType<Map>()
            .map((m) => NativeTrackDescriptor.fromMap(m))
            .toList();
      }
    }, onError: (_) {});

    if (_pendingLoad != null) {
      final args = _pendingLoad!;
      _pendingLoad = null;
      await _methodChannel?.invokeMethod('loadMedia', args);
    }
  }

  Future<void> loadMedia({
    required String uri,
    int startPositionMs = 0,
    bool autoPlay = true,
    List<Map<String, dynamic>> subtitles = const [],
    bool subtitleEnabled = false,
    double speed = 1.0,
    double volume = 1.0,
  }) async {
    final args = <String, dynamic>{
      'uri': uri,
      'startPositionMs': startPositionMs,
      'autoPlay': autoPlay,
      'subtitles': subtitles,
      'subtitleEnabled': subtitleEnabled,
      'speed': speed,
      'volume': volume,
    };

    if (_isAndroidNative) {
      if (_methodChannel == null) {
        _pendingLoad = args;
        return;
      }
      await _methodChannel!.invokeMethod('loadMedia', args);
      return;
    }

    // Desktop / non-Android fallback
    await _disposeFallback();
    try {
      if (!uri.startsWith('content://')) {
        final file = File(uri);
        if (!await file.exists()) {
          state.value = const NativeVideoState(error: 'Video file not found');
          return;
        }
        final ctrl = VideoPlayerController.file(file);
        await ctrl.initialize().timeout(const Duration(seconds: 5));
        if (startPositionMs > 0) {
          await ctrl.seekTo(Duration(milliseconds: startPositionMs));
        }
        await ctrl.setPlaybackSpeed(speed);
        await ctrl.setVolume(volume);
        if (autoPlay) await ctrl.play();
        ctrl.addListener(_syncFallbackState);
        _fallbackController = ctrl;
        _syncFallbackState();
      }
    } catch (e) {
      state.value = NativeVideoState(
        error: 'Video preview unavailable on this platform ($e). Audio extraction & conversion remain supported.',
      );
    }
  }

  void _syncFallbackState() {
    final c = _fallbackController;
    if (c == null || _disposed) return;
    final v = c.value;
    state.value = NativeVideoState(
      isPlaying: v.isPlaying,
      isBuffering: v.isBuffering,
      isReady: v.isInitialized,
      isEnded: v.duration > Duration.zero && v.position >= v.duration,
      positionMs: v.position.inMilliseconds,
      durationMs: v.duration.inMilliseconds,
      videoWidth: v.size.width.round(),
      videoHeight: v.size.height.round(),
      speed: v.playbackSpeed,
      volume: v.volume,
      error: v.hasError ? (v.errorDescription ?? 'Playback error') : null,
    );
  }

  Future<void> play() async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('play');
    } else {
      await _fallbackController?.play();
    }
  }

  Future<void> pause() async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('pause');
    } else {
      await _fallbackController?.pause();
    }
  }

  Future<void> seekTo(int positionMs) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('seekTo', {'positionMs': positionMs});
    } else {
      await _fallbackController?.seekTo(Duration(milliseconds: positionMs));
    }
  }

  Future<void> setSpeed(double speed) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('setSpeed', {'speed': speed});
    } else {
      await _fallbackController?.setPlaybackSpeed(speed);
    }
  }

  Future<void> setVolume(double volume) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('setVolume', {'volume': volume});
    } else {
      await _fallbackController?.setVolume(volume);
    }
  }

  Future<void> setResizeMode(VideoResizeMode mode) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('setResizeMode', {'mode': mode.wireValue});
    }
  }

  Future<void> selectAudioTrack(int groupIndex, int trackIndex) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('selectAudioTrack', {
        'groupIndex': groupIndex,
        'trackIndex': trackIndex,
      });
    }
  }

  Future<void> selectSubtitleTrack({
    required bool enabled,
    int groupIndex = -1,
    int trackIndex = 0,
  }) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('selectSubtitleTrack', {
        'enabled': enabled,
        'groupIndex': groupIndex,
        'trackIndex': trackIndex,
      });
    }
  }

  Future<void> setSubtitleStyle(SubtitleStyleConfig style) async {
    if (_methodChannel != null) {
      await _methodChannel!.invokeMethod('setSubtitleStyle', {
        'fontScale': style.fontScale,
        'bottomFraction': style.bottomFraction,
        'textColor': style.textColorArgb,
        'bgColor': style.bgColorArgb,
      });
    }
  }

  Future<void> _disposeFallback() async {
    final c = _fallbackController;
    _fallbackController = null;
    if (c != null) {
      c.removeListener(_syncFallbackState);
      await c.pause();
      await c.dispose();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _eventSub?.cancel();
    _methodChannel = null;
    await _disposeFallback();
    state.dispose();
    audioTracks.dispose();
    subtitleTracks.dispose();
  }
}

class NativeVideoSurface extends StatefulWidget {
  final NativeVideoController controller;
  final VideoResizeMode resizeMode;
  final String? fallbackThumbnailPath;
  final String? fallbackErrorMessage;

  const NativeVideoSurface({
    super.key,
    required this.controller,
    this.resizeMode = VideoResizeMode.fit,
    this.fallbackThumbnailPath,
    this.fallbackErrorMessage,
  });

  @override
  State<NativeVideoSurface> createState() => _NativeVideoSurfaceState();
}

class _NativeVideoSurfaceState extends State<NativeVideoSurface> {
  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && Platform.isAndroid) {
      return ValueListenableBuilder<NativeVideoState>(
        valueListenable: widget.controller.state,
        builder: (context, vState, _) {
          Widget surface = AndroidView(
            viewType: 'com.v2a.converter/native_video_player',
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: (id) {
              widget.controller._attachAndroidView(id);
            },
          );

          if (widget.resizeMode == VideoResizeMode.original &&
              vState.videoWidth > 0 &&
              vState.videoHeight > 0) {
            final dpr = MediaQuery.of(context).devicePixelRatio;
            final logicalW = vState.videoWidth / dpr;
            final logicalH = vState.videoHeight / dpr;
            surface = Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: logicalW,
                  height: logicalH,
                  child: surface,
                ),
              ),
            );
          }

          return surface;
        },
      );
    }

    // Fallback surface for desktop / widget test environments
    return ValueListenableBuilder<NativeVideoState>(
      valueListenable: widget.controller.state,
      builder: (context, st, _) {
        final ctrl = widget.controller._fallbackController;
        if (ctrl != null && ctrl.value.isInitialized) {
          final boxFit = switch (widget.resizeMode) {
            VideoResizeMode.fill => BoxFit.cover,
            VideoResizeMode.original => BoxFit.none,
            VideoResizeMode.fit => BoxFit.contain,
          };
          return FittedBox(
            fit: boxFit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 640,
              height: ctrl.value.size.height > 0 ? ctrl.value.size.height : 360,
              child: VideoPlayer(ctrl),
            ),
          );
        }

        if (widget.fallbackThumbnailPath != null &&
            File(widget.fallbackThumbnailPath!).existsSync()) {
          return Stack(
            fit: StackFit.expand,
            children: [
              Image.file(File(widget.fallbackThumbnailPath!), fit: BoxFit.contain),
              if (st.error != null || widget.fallbackErrorMessage != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    color: Colors.black54,
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      st.error ?? widget.fallbackErrorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
            ],
          );
        }

        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              st.error ?? widget.fallbackErrorMessage ?? 'Video Player Ready',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
        );
      },
    );
  }
}
