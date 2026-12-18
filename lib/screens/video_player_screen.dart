import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../models/media_asset.dart';
import '../services/database_service.dart';
import '../services/media_metadata_service.dart';
import '../services/media_repository.dart';
import '../services/media_storage_bridge.dart';
import '../services/subtitle_sync_helper.dart';
import '../utils/app_transitions.dart';
import '../widgets/native_video_player.dart';
import 'conversion_settings_screen.dart';
import 'media_details_screen.dart';

class VideoPlayerScreen extends StatefulWidget {
  final List<MediaAsset> playlist;
  final int initialIndex;
  final void Function(MediaAsset asset)? onConvertToAudio;
  final void Function(MediaAsset asset)? onEditAudio;
  final void Function(MediaAsset asset)? onEditMetadata;

  const VideoPlayerScreen({
    super.key,
    required this.playlist,
    this.initialIndex = 0,
    this.onConvertToAudio,
    this.onEditAudio,
    this.onEditMetadata,
  }) : assert(playlist.length > 0);

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  static const List<double> _speedOptions = [
    0.25,
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  final NativeVideoController _controller = NativeVideoController();
  final DatabaseService _db = DatabaseService();
  final MediaStorageBridge _bridge = MediaStorageBridge();
  final MediaRepository _repo = MediaRepository();

  late int _currentIndex;
  late MediaAsset _currentAsset;
  List<ExternalSubtitleAttachment> _externalSubs = [];
  SubtitleStyleConfig _subtitleStyle = const SubtitleStyleConfig();
  String? _activeSubtitleUri;
  int? _activeEmbeddedSubStreamIdx;
  bool _subtitleSyncApplying = false;

  VideoResizeMode _resizeMode = VideoResizeMode.fit;
  bool _isFullScreen = false;
  bool _isInPipMode = false;
  bool _pipSupported = false;
  bool _controlsVisible = true;
  double _speed = 1.0;
  double _volume = 1.0;
  bool _isMuted = false;
  double _brightness = 0.5;

  bool _isScrubbing = false;
  double _scrubMs = 0.0;
  bool _showResumePill = false;
  int _resumedFromMs = 0;

  String? _hudBadgeText;
  IconData? _hudBadgeIcon;
  Timer? _autoHideTimer;
  Timer? _hudClearTimer;
  int _lastPositionSavedMs = 0;
  DateTime _lastSaveWallClock = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<bool>? _pipSub;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.playlist.length - 1);
    _currentAsset = widget.playlist[_currentIndex];
    _controller.state.addListener(_onPlayerStateChanged);
    _initEnvironment();
    _loadCurrentVideo(resumeSaved: true);
  }

  Future<void> _initEnvironment() async {
    _bridge.ensureInitialized();
    _pipSupported = await _bridge.isPipSupported();
    final curBrightness = await _bridge.getBrightness();
    if (curBrightness >= 0.0 && curBrightness <= 1.0) {
      _brightness = curBrightness;
    }
    _pipSub = _bridge.pipModeStream.listen((pip) {
      if (mounted) {
        setState(() {
          _isInPipMode = pip;
          if (pip) _controlsVisible = false;
        });
      }
    });
    if (mounted) setState(() {});
  }

  void _onPlayerStateChanged() {
    final st = _controller.state.value;
    if (!st.isPlaying) return;
    final now = DateTime.now();
    if (now.difference(_lastSaveWallClock).inSeconds >= 5 &&
        (st.positionMs - _lastPositionSavedMs).abs() >= 1000) {
      _lastSaveWallClock = now;
      _lastPositionSavedMs = st.positionMs;
      unawaited(_repo.updatePlaybackPosition(_currentAsset.id, st.positionMs));
    }
  }

  Future<void> _loadCurrentVideo({
    required bool resumeSaved,
    int? overrideStartMs,
    bool autoPlay = true,
  }) async {
    setState(() {
      _currentAsset = widget.playlist[_currentIndex];
      _showResumePill = false;
    });

    // Hydrate deep FFprobe analysis (audio & subtitle tracks) if needed
    if (_currentAsset.needsReanalysis) {
      unawaited(() async {
        final analyzed = await _repo.analyzeAsset(_currentAsset);
        if (mounted && analyzed.id == _currentAsset.id) {
          setState(() => _currentAsset = analyzed);
        }
      }());
    }

    _externalSubs = await _db.getExternalSubtitlesForAsset(_currentAsset.id);
    if (!mounted) return;

    final startPos = overrideStartMs ??
        (resumeSaved && _currentAsset.lastPlaybackPositionMs > 3000
            ? _currentAsset.lastPlaybackPositionMs
            : 0);
    if (startPos > 3000) {
      _resumedFromMs = startPos;
      _showResumePill = true;
      Future.delayed(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showResumePill = false);
      });
    }

    final subConfigs = await _buildSubtitleConfigurations();
    final hasAnySub =
        subConfigs.isNotEmpty || _currentAsset.hasSubtitles;
    if (_subtitleStyle.enabled && !hasAnySub) {
      _subtitleStyle = _subtitleStyle.copyWith(enabled: false);
    }

    await _controller.loadMedia(
      uri: _currentAsset.playbackUri,
      startPositionMs: startPos,
      autoPlay: autoPlay,
      subtitles: subConfigs,
      subtitleEnabled: _subtitleStyle.enabled,
      speed: _speed,
      volume: _isMuted ? 0.0 : _volume,
    );
    await _controller.setResizeMode(_resizeMode);
    await _controller.setSubtitleStyle(_subtitleStyle);
    _scheduleAutoHide();
  }

  Future<List<Map<String, dynamic>>> _buildSubtitleConfigurations() async {
    final list = <Map<String, dynamic>>[];

    for (final ext in _externalSubs) {
      var targetUri = ext.uri;
      if (_subtitleStyle.offsetMs != 0 &&
          !ext.fileName.toLowerCase().endsWith('.ass') &&
          !ext.fileName.toLowerCase().endsWith('.ssa')) {
        final raw = await _bridge.readTextFromUri(ext.uri);
        if (raw != null && raw.isNotEmpty) {
          final shiftedPath = await SubtitleSyncHelper.createShiftedTempSubtitleFile(
            rawContent: raw,
            fileName: ext.fileName,
            offsetMs: _subtitleStyle.offsetMs,
          );
          if (shiftedPath != null) {
            targetUri = shiftedPath;
          }
        }
      }
      list.add({
        'uri': targetUri,
        'label': _subtitleStyle.offsetMs != 0
            ? '${ext.fileName} (${_subtitleStyle.offsetMs > 0 ? '+' : ''}${_subtitleStyle.offsetMs}ms)'
            : ext.fileName,
        'language': ext.language,
        'mimeType': ext.mimeType,
      });
    }

    if (_subtitleStyle.offsetMs != 0 &&
        _activeEmbeddedSubStreamIdx != null &&
        _externalSubs.isEmpty) {
      final extracted = await MediaMetadataService().extractEmbeddedSubtitleToTemp(
        uriOrPath: _currentAsset.executableInputRef,
        subtitleStreamIndex: _activeEmbeddedSubStreamIdx!,
      );
      if (extracted != null) {
        final raw = await File(extracted).readAsString();
        final shifted = await SubtitleSyncHelper.createShiftedTempSubtitleFile(
          rawContent: raw,
          fileName: 'embedded_sync.srt',
          offsetMs: _subtitleStyle.offsetMs,
        );
        if (shifted != null) {
          list.add({
            'uri': shifted,
            'label': 'Embedded Sync (${_subtitleStyle.offsetMs > 0 ? '+' : ''}${_subtitleStyle.offsetMs}ms)',
            'language': 'und',
            'mimeType': 'application/x-subrip',
          });
        }
      }
    }

    return list;
  }

  void _persistCurrentPosition() {
    final pos = _controller.state.value.positionMs;
    if (pos > 0) {
      _lastPositionSavedMs = pos;
      unawaited(_repo.updatePlaybackPosition(_currentAsset.id, pos));
    }
  }

  @override
  void dispose() {
    _persistCurrentPosition();
    _autoHideTimer?.cancel();
    _hudClearTimer?.cancel();
    _pipSub?.cancel();
    _controller.state.removeListener(_onPlayerStateChanged);
    _controller.dispose();
    if (_isFullScreen) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _bridge.setBrightness(-1.0);
    super.dispose();
  }

  void _scheduleAutoHide() {
    _autoHideTimer?.cancel();
    _autoHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _controller.state.value.isPlaying && !_isScrubbing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _showHud(IconData icon, String text) {
    _hudClearTimer?.cancel();
    setState(() {
      _hudBadgeIcon = icon;
      _hudBadgeText = text;
    });
    _hudClearTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) {
        setState(() {
          _hudBadgeIcon = null;
          _hudBadgeText = null;
        });
      }
    });
  }

  void _toggleControls() {
    setState(() {
      _controlsVisible = !_controlsVisible;
      if (_controlsVisible) _scheduleAutoHide();
    });
  }

  Future<void> _seekRelative(int seconds) async {
    final st = _controller.state.value;
    final dur = st.durationMs > 0 ? st.durationMs : _currentAsset.durationMs;
    final target = (st.positionMs + seconds * 1000).clamp(
      0,
      dur > 0 ? dur : st.positionMs + 600000,
    );
    await _controller.seekTo(target);
    _showHud(
      seconds < 0 ? Icons.replay_10_rounded : Icons.forward_10_rounded,
      '${seconds > 0 ? '+' : ''}${seconds}s',
    );
    _scheduleAutoHide();
  }

  Future<void> _togglePlayPause() async {
    if (_controller.state.value.isPlaying) {
      await _controller.pause();
      _persistCurrentPosition();
    } else {
      await _controller.play();
    }
    _scheduleAutoHide();
  }

  Future<void> _toggleFullScreen() async {
    setState(() => _isFullScreen = !_isFullScreen);
    if (_isFullScreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _cycleAspectMode() async {
    const modes = VideoResizeMode.values;
    final next = modes[(_resizeMode.index + 1) % modes.length];
    setState(() => _resizeMode = next);
    await _controller.setResizeMode(next);
    _showHud(Icons.aspect_ratio_rounded, next.label);
    _scheduleAutoHide();
  }

  Future<void> _switchPlaylistItem(int delta) async {
    final targetIdx = _currentIndex + delta;
    if (targetIdx < 0 || targetIdx >= widget.playlist.length) return;
    _persistCurrentPosition();
    _currentIndex = targetIdx;
    await _loadCurrentVideo(resumeSaved: true);
  }

  Future<void> _enterPip() async {
    final st = _controller.state.value;
    final w = st.videoWidth > 0 ? st.videoWidth : (_currentAsset.videoWidth ?? 16);
    final h = st.videoHeight > 0 ? st.videoHeight : (_currentAsset.videoHeight ?? 9);
    await _bridge.enterPipMode(width: w, height: h);
  }

  Future<void> _importExternalSubtitle() async {
    final picked = await _bridge.pickSubtitleSaf();
    if (picked == null || !mounted) return;
    final attachment = ExternalSubtitleAttachment(
      id: const Uuid().v4(),
      assetId: _currentAsset.id,
      uri: picked.contentUri,
      fileName: picked.displayName,
      mimeType: picked.mimeType,
      addedAt: DateTime.now(),
    );
    await _db.upsertExternalSubtitle(attachment);
    _externalSubs = await _db.getExternalSubtitlesForAsset(_currentAsset.id);
    _activeSubtitleUri = attachment.uri;
    _subtitleStyle = _subtitleStyle.copyWith(enabled: true);

    final pos = _controller.state.value.positionMs;
    final wasPlaying = _controller.state.value.isPlaying;
    final subs = await _buildSubtitleConfigurations();
    await _controller.loadMedia(
      uri: _currentAsset.playbackUri,
      startPositionMs: pos,
      autoPlay: wasPlaying,
      subtitles: subs,
      subtitleEnabled: true,
      speed: _speed,
      volume: _isMuted ? 0.0 : _volume,
    );
    await _controller.setSubtitleStyle(_subtitleStyle);
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Loaded subtitle: ${picked.displayName}')),
      );
    }
  }

  Future<void> _applySubtitleSyncOffset(int newOffsetMs) async {
    if (_subtitleSyncApplying) return;
    setState(() {
      _subtitleSyncApplying = true;
      _subtitleStyle = _subtitleStyle.copyWith(
        offsetMs: newOffsetMs.clamp(-10000, 10000),
        enabled: true,
      );
    });
    final pos = _controller.state.value.positionMs;
    final wasPlaying = _controller.state.value.isPlaying;
    final subs = await _buildSubtitleConfigurations();
    await _controller.loadMedia(
      uri: _currentAsset.playbackUri,
      startPositionMs: pos,
      autoPlay: wasPlaying,
      subtitles: subs,
      subtitleEnabled: true,
      speed: _speed,
      volume: _isMuted ? 0.0 : _volume,
    );
    await _controller.setSubtitleStyle(_subtitleStyle);
    if (mounted) setState(() => _subtitleSyncApplying = false);
  }

  void _openSubtitleSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final liveTracks = _controller.subtitleTracks.value;
          final probedTracks = _currentAsset.subtitleTracks;
          final textColors = <Color>[
            Colors.white,
            Colors.yellowAccent,
            Colors.cyanAccent,
            Colors.lightGreenAccent,
          ];

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Subtitles & Styling',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Switch(
                        value: _subtitleStyle.enabled,
                        onChanged: (v) async {
                          setSheetState(() {
                            _subtitleStyle = _subtitleStyle.copyWith(enabled: v);
                          });
                          setState(() {});
                          await _controller.selectSubtitleTrack(enabled: v);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _importExternalSubtitle();
                    },
                    icon: const Icon(Icons.subtitles_outlined, size: 18),
                    label: const Text('Import Subtitle (.srt, .vtt, .ass via SAF)'),
                  ),
                  const SizedBox(height: 12),

                  if (liveTracks.isNotEmpty) ...[
                    const Text(
                      'Active & Embedded Subtitle Tracks',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    ...liveTracks.map((t) {
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          t.selected
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          size: 18,
                          color: t.selected ? Theme.of(ctx).colorScheme.primary : null,
                        ),
                        title: Text(t.displayName, style: const TextStyle(fontSize: 13)),
                        onTap: () async {
                          _activeEmbeddedSubStreamIdx = t.trackIndex;
                          setSheetState(() {
                            _subtitleStyle = _subtitleStyle.copyWith(enabled: true);
                          });
                          setState(() {});
                          await _controller.selectSubtitleTrack(
                            enabled: true,
                            groupIndex: t.groupIndex,
                            trackIndex: t.trackIndex,
                          );
                        },
                      );
                    }),
                  ] else if (probedTracks.isNotEmpty) ...[
                    const Text(
                      'Detected Container Subtitles',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    ...probedTracks.map((t) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.closed_caption_outlined, size: 18),
                          title: Text(t.displayName, style: const TextStyle(fontSize: 12)),
                          onTap: () {
                            _activeEmbeddedSubStreamIdx = t.subtitleStreamIndex;
                          },
                        )),
                  ],

                  if (_externalSubs.isNotEmpty) ...[
                    const Divider(),
                    const Text(
                      'Imported External Subtitles',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    ..._externalSubs.map((ext) => ListTile(
                          dense: true,
                          leading: Icon(
                            _activeSubtitleUri == ext.uri
                                ? Icons.check_circle_rounded
                                : Icons.description_outlined,
                            size: 18,
                          ),
                          title: Text(ext.fileName, style: const TextStyle(fontSize: 12)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () async {
                              await _db.deleteExternalSubtitle(ext.id);
                              _externalSubs =
                                  await _db.getExternalSubtitlesForAsset(_currentAsset.id);
                              setSheetState(() {});
                            },
                          ),
                        )),
                  ],

                  const Divider(height: 24),
                  const Text(
                    'Subtitle Sync Offset',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_subtitleStyle.offsetMs >= 0 ? '+' : ''}${_subtitleStyle.offsetMs} ms',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Wrap(
                        spacing: 6,
                        children: [-500, -100, 0, 100, 500].map((delta) {
                          return ActionChip(
                            label: Text(
                              delta == 0 ? 'Reset' : '${delta > 0 ? '+' : ''}${delta}ms',
                              style: const TextStyle(fontSize: 11),
                            ),
                            onPressed: _subtitleSyncApplying
                                ? null
                                : () async {
                                    final next =
                                        delta == 0 ? 0 : _subtitleStyle.offsetMs + delta;
                                    await _applySubtitleSyncOffset(next);
                                    setSheetState(() {});
                                  },
                          );
                        }).toList(),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Font Size', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text('${(_subtitleStyle.fontScale * 100).round()}%', style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                  Slider(
                    value: _subtitleStyle.fontScale,
                    min: 0.7,
                    max: 1.8,
                    divisions: 11,
                    onChanged: (v) async {
                      setSheetState(() {
                        _subtitleStyle = _subtitleStyle.copyWith(fontScale: v);
                      });
                      await _controller.setSubtitleStyle(_subtitleStyle);
                    },
                  ),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Vertical Position', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text('${(_subtitleStyle.bottomFraction * 100).round()}%', style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                  Slider(
                    value: _subtitleStyle.bottomFraction,
                    min: 0.03,
                    max: 0.30,
                    onChanged: (v) async {
                      setSheetState(() {
                        _subtitleStyle = _subtitleStyle.copyWith(bottomFraction: v);
                      });
                      await _controller.setSubtitleStyle(_subtitleStyle);
                    },
                  ),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Background Opacity', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      Text(
                        '${(((_subtitleStyle.bgColorArgb >> 24) & 0xFF) / 255 * 100).round()}%',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  Slider(
                    value: ((_subtitleStyle.bgColorArgb >> 24) & 0xFF) / 255.0,
                    min: 0.0,
                    max: 0.9,
                    onChanged: (v) async {
                      final alpha = (v * 255).round().clamp(0, 255);
                      setSheetState(() {
                        _subtitleStyle = _subtitleStyle.copyWith(bgColorArgb: alpha << 24);
                      });
                      await _controller.setSubtitleStyle(_subtitleStyle);
                    },
                  ),

                  const Text('Text Color', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Row(
                    children: textColors.map((c) {
                      final selected = _subtitleStyle.textColorArgb == c.toARGB32();
                      return Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: GestureDetector(
                          onTap: () async {
                            setSheetState(() {
                              _subtitleStyle =
                                  _subtitleStyle.copyWith(textColorArgb: c.toARGB32());
                            });
                            await _controller.setSubtitleStyle(_subtitleStyle);
                          },
                          child: CircleAvatar(
                            radius: 15,
                            backgroundColor: c,
                            child: selected
                                ? const Icon(Icons.check, size: 16, color: Colors.black)
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openAudioTracksSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ValueListenableBuilder<List<NativeTrackDescriptor>>(
          valueListenable: _controller.audioTracks,
          builder: (ctx, liveTracks, _) {
            final probed = _currentAsset.audioTracks;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Audio Tracks',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  if (liveTracks.isEmpty && probed.isEmpty)
                    const Text(
                      'No playable audio tracks detected in this video.',
                      style: TextStyle(fontSize: 13),
                    )
                  else if (liveTracks.isNotEmpty)
                    ...liveTracks.map((t) => ListTile(
                          leading: Icon(
                            t.selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            color: t.selected
                                ? Theme.of(ctx).colorScheme.primary
                                : null,
                          ),
                          title: Text(t.displayName),
                          subtitle: t.supported
                              ? null
                              : const Text(
                                  'Codec unsupported on device hardware decoder — extraction still works via FFmpeg',
                                  style: TextStyle(fontSize: 11, color: Colors.orange),
                                ),
                          onTap: () async {
                            if (!t.supported) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Device hardware player cannot decode this track; extract it with V2A Converter instead.',
                                  ),
                                ),
                              );
                              return;
                            }
                            await _controller.selectAudioTrack(
                              t.groupIndex,
                              t.trackIndex,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                        ))
                  else
                    ...probed.map((t) => ListTile(
                          leading: const Icon(Icons.audiotrack_rounded),
                          title: Text(t.displayName),
                        )),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _openDetails() {
    _controller.pause();
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(
        MediaDetailsScreen(
          asset: _currentAsset,
          onConvert: () {
            Navigator.pop(context);
            _handleConvertAction();
          },
          onEditAudio: widget.onEditAudio == null
              ? null
              : () {
                  Navigator.pop(context);
                  _repo.setActiveAsset(_currentAsset);
                  widget.onEditAudio!(_currentAsset);
                },
          onEditMetadata: widget.onEditMetadata == null
              ? null
              : () {
                  Navigator.pop(context);
                  _repo.setActiveAsset(_currentAsset);
                  widget.onEditMetadata!(_currentAsset);
                },
        ),
      ),
    );
  }

  void _handleConvertAction() {
    _controller.pause();
    _persistCurrentPosition();
    _repo.setActiveAsset(_currentAsset);
    if (widget.onConvertToAudio != null) {
      Navigator.of(context).pop();
      widget.onConvertToAudio!(_currentAsset);
    } else {
      Navigator.of(context).push(
        AppTransitions.slideFadeRoute(
          ConversionSettingsScreen(mediaFile: _currentAsset.toMediaFile()),
        ),
      );
    }
  }

  String _formatDurationMs(int ms) {
    final d = Duration(milliseconds: ms.clamp(0, 86400000 * 7));
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasPrev = _currentIndex > 0;
    final hasNext = _currentIndex + 1 < widget.playlist.length;

    return PopScope(
      canPop: !_isFullScreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullScreen) {
          _toggleFullScreen();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: (_isFullScreen || _isInPipMode)
            ? null
            : AppBar(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                title: Text(
                  _currentAsset.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Media Details',
                    icon: const Icon(Icons.info_outline_rounded),
                    onPressed: _openDetails,
                  ),
                  if (_pipSupported)
                    IconButton(
                      tooltip: 'Picture-in-Picture',
                      icon: const Icon(Icons.picture_in_picture_alt_rounded),
                      onPressed: _enterPip,
                    ),
                ],
              ),
        body: ValueListenableBuilder<NativeVideoState>(
          valueListenable: _controller.state,
          builder: (context, vState, _) {
            final totalMs =
                vState.durationMs > 0 ? vState.durationMs : _currentAsset.durationMs;
            final currentMs = _isScrubbing
                ? _scrubMs.round()
                : vState.positionMs.clamp(0, totalMs > 0 ? totalMs : vState.positionMs + 1);

            final playerViewport = Container(
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: NativeVideoSurface(
                      controller: _controller,
                      resizeMode: _resizeMode,
                      fallbackThumbnailPath: _currentAsset.thumbnailPath,
                      fallbackErrorMessage: vState.error,
                    ),
                  ),

                  // Gesture zone: tap toggle, left/right double-tap seek, left/right vertical brightness & volume
                  if (!_isInPipMode)
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _toggleControls,
                            onDoubleTap: () => _seekRelative(-10),
                            onVerticalDragUpdate: (details) async {
                              final delta = -(details.delta.dy / 220.0);
                              _brightness = (_brightness + delta).clamp(0.05, 1.0);
                              await _bridge.setBrightness(_brightness);
                              _showHud(
                                Icons.brightness_6_rounded,
                                'Brightness ${(_brightness * 100).round()}%',
                              );
                            },
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _toggleControls,
                            onDoubleTap: () => _seekRelative(10),
                            onVerticalDragUpdate: (details) async {
                              final delta = -(details.delta.dy / 220.0);
                              _volume = (_volume + delta).clamp(0.0, 1.0);
                              _isMuted = _volume == 0.0;
                              await _controller.setVolume(_volume);
                              _showHud(
                                _isMuted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                'Volume ${(_volume * 100).round()}%',
                              );
                            },
                          ),
                        ),
                      ],
                    ),

                  if (vState.isBuffering && !_isInPipMode)
                    const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),

                  if (_hudBadgeText != null && !_isInPipMode)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_hudBadgeIcon != null) ...[
                              Icon(_hudBadgeIcon, color: Colors.white, size: 22),
                              const SizedBox(width: 8),
                            ],
                            Text(
                              _hudBadgeText!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  if (_showResumePill && !_isInPipMode)
                    Positioned(
                      left: 14,
                      bottom: _controlsVisible ? 110 : 20,
                      child: Material(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            setState(() => _showResumePill = false);
                            _controller.seekTo(0);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Text(
                              'Resumed ${_formatDurationMs(_resumedFromMs)} • Tap to restart',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  if (vState.error != null && !_isInPipMode)
                    Align(
                      alignment: Alignment.center,
                      child: Container(
                        margin: const EdgeInsets.all(20),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: Colors.orangeAccent,
                              size: 36,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              vState.error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              children: [
                                OutlinedButton(
                                  onPressed: () =>
                                      _loadCurrentVideo(resumeSaved: false),
                                  child: const Text('Retry'),
                                ),
                                FilledButton.tonal(
                                  onPressed: _handleConvertAction,
                                  child: const Text('Extract Audio'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Auto-hiding Studio Controls Overlay
                  if (_controlsVisible && !_isInPipMode)
                    _buildControlsOverlay(
                      theme: theme,
                      vState: vState,
                      currentMs: currentMs,
                      totalMs: totalMs,
                      hasPrev: hasPrev,
                      hasNext: hasNext,
                    ),
                ],
              ),
            );

            if (_isFullScreen || _isInPipMode) {
              return SafeArea(
                top: false,
                bottom: false,
                child: playerViewport,
              );
            }

            return Column(
              children: [
                SizedBox(
                  height: MediaQuery.of(context).size.height * 0.36,
                  child: playerViewport,
                ),
                Expanded(
                  child: Container(
                    color: theme.scaffoldBackgroundColor,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _handleConvertAction,
                                icon: const Icon(Icons.audiotrack_rounded, size: 18),
                                label: const Text('Extract Audio'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: _openDetails,
                                icon: const Icon(Icons.analytics_outlined, size: 18),
                                label: const Text('Media Info'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (_currentAsset.resolutionString.isNotEmpty)
                              Chip(label: Text(_currentAsset.resolutionString)),
                            if (_currentAsset.videoCodec != null)
                              Chip(label: Text(_currentAsset.videoCodec!.toUpperCase())),
                            Chip(label: Text(_currentAsset.formattedDuration)),
                            Chip(label: Text(_currentAsset.formattedSize)),
                            Chip(
                              label: Text(
                                '${_currentAsset.audioTracks.length} Audio Track(s)',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Card(
                          child: Column(
                            children: [
                              ListTile(
                                leading: const Icon(Icons.audiotrack_rounded),
                                title: const Text('Audio Tracks'),
                                subtitle: Text(
                                  _currentAsset.audioTracks.isEmpty
                                      ? 'Inspect tracks inside player'
                                      : _currentAsset.audioTracks
                                          .map((t) => t.codec.toUpperCase())
                                          .join(', '),
                                ),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: _openAudioTracksSheet,
                              ),
                              const Divider(height: 1),
                              ListTile(
                                leading: const Icon(Icons.subtitles_rounded),
                                title: const Text('Subtitles & Synchronization'),
                                subtitle: Text(
                                  _subtitleStyle.enabled
                                      ? 'On • ${(_subtitleStyle.fontScale * 100).round()}% size'
                                      : 'Off • Embedded, SRT, VTT, ASS supported',
                                ),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: _openSubtitleSheet,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildControlsOverlay({
    required ThemeData theme,
    required NativeVideoState vState,
    required int currentMs,
    required int totalMs,
    required bool hasPrev,
    required bool hasNext,
  }) {
    final liveSubsAvailable = _controller.subtitleTracks.value.isNotEmpty ||
        _currentAsset.hasSubtitles ||
        _externalSubs.isNotEmpty;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent, Colors.black87],
        ),
      ),
      child: Column(
        children: [
          // Top compact bar inside player
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                if (_isFullScreen)
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                    onPressed: _toggleFullScreen,
                  ),
                if (_isFullScreen)
                  Expanded(
                    child: Text(
                      _currentAsset.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                IconButton(
                  tooltip: 'Audio Tracks',
                  icon: const Icon(Icons.audiotrack_rounded, color: Colors.white),
                  onPressed: _openAudioTracksSheet,
                ),
                IconButton(
                  tooltip: liveSubsAvailable ? 'Subtitles' : 'Import Subtitles',
                  icon: Icon(
                    _subtitleStyle.enabled
                        ? Icons.closed_caption_rounded
                        : Icons.closed_caption_off_rounded,
                    color: _subtitleStyle.enabled
                        ? Colors.lightBlueAccent
                        : Colors.white,
                  ),
                  onPressed: _openSubtitleSheet,
                ),
                IconButton(
                  tooltip: 'Aspect: ${_resizeMode.label}',
                  icon: const Icon(Icons.aspect_ratio_rounded, color: Colors.white),
                  onPressed: _cycleAspectMode,
                ),
                PopupMenuButton<double>(
                  tooltip: 'Playback Speed',
                  initialValue: _speed,
                  onSelected: (spd) async {
                    setState(() => _speed = spd);
                    await _controller.setSpeed(spd);
                    _scheduleAutoHide();
                  },
                  itemBuilder: (_) => _speedOptions
                      .map((s) => PopupMenuItem(value: s, child: Text('${s}x')))
                      .toList(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Text(
                      '${_speed}x',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const Spacer(),

          // Center Transport Row
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(
                    Icons.skip_previous_rounded,
                    color: hasPrev ? Colors.white : Colors.white38,
                    size: 32,
                  ),
                  onPressed: hasPrev ? () => _switchPlaylistItem(-1) : null,
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 34),
                  onPressed: () => _seekRelative(-10),
                ),
                const SizedBox(width: 12),
                IconButton(
                  icon: Icon(
                    vState.isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_fill_rounded,
                    color: Colors.white,
                    size: 58,
                  ),
                  onPressed: _togglePlayPause,
                ),
                const SizedBox(width: 12),
                IconButton(
                  icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 34),
                  onPressed: () => _seekRelative(10),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: hasNext ? Colors.white : Colors.white38,
                    size: 32,
                  ),
                  onPressed: hasNext ? () => _switchPlaylistItem(1) : null,
                ),
              ],
            ),
          ),

          const Spacer(),

          // Bottom Timeline + Volume + Fullscreen Row
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                    activeTrackColor: theme.colorScheme.primary,
                    inactiveTrackColor: Colors.white30,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: currentMs.toDouble(),
                    min: 0.0,
                    max: (totalMs > 0 ? totalMs : 1).toDouble(),
                    onChangeStart: (v) {
                      _autoHideTimer?.cancel();
                      setState(() {
                        _isScrubbing = true;
                        _scrubMs = v;
                      });
                    },
                    onChanged: (v) => setState(() => _scrubMs = v),
                    onChangeEnd: (v) async {
                      await _controller.seekTo(v.round());
                      if (mounted) {
                        setState(() => _isScrubbing = false);
                        _scheduleAutoHide();
                      }
                    },
                  ),
                ),
                Row(
                  children: [
                    Text(
                      '${_formatDurationMs(currentMs)} / ${_formatDurationMs(totalMs)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        _isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: () async {
                        setState(() => _isMuted = !_isMuted);
                        await _controller.setVolume(_isMuted ? 0.0 : _volume);
                        _scheduleAutoHide();
                      },
                    ),
                    SizedBox(
                      width: 72,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
                          activeTrackColor: Colors.white,
                          inactiveTrackColor: Colors.white30,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: _isMuted ? 0.0 : _volume,
                          min: 0.0,
                          max: 1.0,
                          onChanged: (v) async {
                            setState(() {
                              _volume = v;
                              _isMuted = v == 0.0;
                            });
                            await _controller.setVolume(v);
                            _scheduleAutoHide();
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        _isFullScreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: _toggleFullScreen,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
