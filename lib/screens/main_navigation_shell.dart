import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../models/app_info.dart';
import '../models/conversion_config.dart';
import '../models/media_asset.dart';
import '../services/android_integration_service.dart';
import '../services/audio_player_service.dart';
import '../services/github_update_service.dart';
import '../services/job_queue_service.dart';
import '../services/media_repository.dart';
import '../utils/app_transitions.dart';
import 'audio_player_screen.dart';
import 'audio_section_screen.dart';
import 'home_screen.dart';
import 'media_browser_screen.dart';
import 'settings_screen.dart';
import 'studio_screen.dart';
import 'tools_section_screen.dart';
import 'video_section_screen.dart';

class MainNavigationShell extends StatefulWidget {
  final int initialIndex;

  const MainNavigationShell({super.key, this.initialIndex = 0});

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell> {
  final GlobalKey<VideoSectionScreenState> _videoKey =
      GlobalKey<VideoSectionScreenState>();
  final GlobalKey<AudioSectionScreenState> _audioKey =
      GlobalKey<AudioSectionScreenState>();
  final GlobalKey<ToolsSectionScreenState> _toolsKey =
      GlobalKey<ToolsSectionScreenState>();
  final GlobalKey<MediaBrowserScreenState> _libraryKey =
      GlobalKey<MediaBrowserScreenState>();

  late int _currentIndex;
  final List<int> _tabHistory = [];
  DateTime? _lastBackPressAt;
  int _requestSeq = 1;
  StreamSubscription<List<IncomingSharedMediaItem>>? _sharedSub;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, 4);
    _setupAndroidIntegration();
  }

  Future<void> _setupAndroidIntegration() async {
    final integration = AndroidIntegrationService();
    final initialMedia = await integration.initAndConsumeInitialSharedMedia();
    if (initialMedia.isNotEmpty && mounted) {
      await _handleIncomingMedia(initialMedia);
    }

    _sharedSub = integration.sharedMediaStream.listen((items) {
      if (items.isNotEmpty && mounted) {
        _handleIncomingMedia(items);
      }
    });
  }

  Future<void> _handleIncomingMedia(List<IncomingSharedMediaItem> items) async {
    final imported = await MediaRepository().importIncomingMediaItems(items);
    if (!mounted) return;
    if (imported.isNotEmpty) {
      _openConvert(assets: imported);
    }
  }

  @override
  void dispose() {
    _sharedSub?.cancel();
    super.dispose();
  }

  void _selectTab(int nextIndex) {
    if (nextIndex == _currentIndex) return;
    setState(() {
      if (_tabHistory.isEmpty || _tabHistory.last != _currentIndex) {
        _tabHistory.add(_currentIndex);
        if (_tabHistory.length > 12) {
          _tabHistory.removeAt(0);
        }
      }
      _currentIndex = nextIndex;
    });
  }

  void _openConvert({
    List<MediaAsset> assets = const [],
    List<String> filePaths = const [],
    ConversionPreset? preset,
    AudioFormat? format,
  }) {
    final paths = assets.isNotEmpty
        ? assets.map((a) => a.executableInputRef).toList()
        : filePaths;
    _requestSeq++;
    _selectTab(3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _toolsKey.currentState?.openConvertRequest(
        StudioLaunchRequest(
          requestId: _requestSeq,
          mode: StudioSubMode.convert,
          filePaths: paths,
          preset: preset,
          format: format,
        ),
      );
    });
  }

  void _openAudioEditor({MediaAsset? asset, String? filePath}) async {
    if (asset != null) {
      await MediaRepository().setActiveAsset(asset);
    }
    if (!mounted) return;
    _selectTab(2);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _audioKey.currentState?.openMode(
        AudioSectionSubMode.editor,
        filePath: asset?.executableInputRef ?? filePath,
      );
    });
  }

  void _openAudioMetadata({MediaAsset? asset, String? filePath}) async {
    if (asset != null) {
      await MediaRepository().setActiveAsset(asset);
    }
    if (!mounted) return;
    _selectTab(2);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _audioKey.currentState?.openMode(
        AudioSectionSubMode.metadata,
        filePath: asset?.executableInputRef ?? filePath,
      );
    });
  }

  void _openQueue() {
    _selectTab(3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _toolsKey.currentState?.openQueue();
    });
  }

  void _openSettings() {
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const SettingsScreen()),
    );
  }

  bool _handleActiveTabBack() {
    switch (_currentIndex) {
      case 1:
        return _videoKey.currentState?.handleBack() ?? false;
      case 2:
        return _audioKey.currentState?.handleBack() ?? false;
      case 3:
        return _toolsKey.currentState?.handleBack() ?? false;
      case 4:
        return _libraryKey.currentState?.handleBack() ?? false;
      default:
        return false;
    }
  }

  void _onSystemBackPressed() {
    if (_handleActiveTabBack()) return;

    if (_tabHistory.isNotEmpty) {
      final prev = _tabHistory.removeLast();
      setState(() => _currentIndex = prev.clamp(0, 4));
      return;
    }

    if (_currentIndex != 0) {
      setState(() => _currentIndex = 0);
      return;
    }

    final now = DateTime.now();
    if (_lastBackPressAt == null ||
        now.difference(_lastBackPressAt!) > const Duration(seconds: 2)) {
      _lastBackPressAt = now;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 2),
          content: Text('Press back again to exit V2A'),
        ),
      );
      return;
    }

    SystemNavigator.pop();
  }

  static const List<String> _tabTitles = [
    'V2A Studio',
    'Video Studio',
    'Audio Studio',
    'Audio Tools',
    'Media Library',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final queue = Provider.of<JobQueueService>(context);
    final updater = Provider.of<GitHubUpdateService?>(context);
    final playerService = Provider.of<AudioPlayerService?>(context);

    final activeCount = queue.activeJobCount;
    final hasUpdate = updater?.lastResult?.hasUpdate ?? false;
    final currentAudioPath = playerService?.currentFilePath;
    final currentAsset = playerService?.currentAsset;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _onSystemBackPressed();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _tabHistory.isNotEmpty || _currentIndex != 0
              ? IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _onSystemBackPressed,
                )
              : null,
          title: Row(
            children: [
              Flexible(
                child: Text(
                  _tabTitles[_currentIndex],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                ),
              ),
              if (_currentIndex == 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    AppInfo.version,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            if (activeCount > 0)
              IconButton(
                tooltip: 'Batch Queue ($activeCount active)',
                onPressed: _openQueue,
                icon: Badge(
                  label: Text('$activeCount'),
                  child: const Icon(Icons.layers_rounded),
                ),
              ),
            IconButton(
              tooltip: 'Settings & Updates',
              onPressed: _openSettings,
              icon: Badge(
                isLabelVisible: hasUpdate,
                smallSize: 8,
                child: const Icon(Icons.settings_outlined),
              ),
            ),
          ],
        ),
        body: IndexedStack(
          index: _currentIndex,
          children: [
            HomeScreen(
              embeddedInShell: true,
              onOpenVideo: () => _selectTab(1),
              onOpenAudio: () => _selectTab(2),
              onOpenConvert: () => _openConvert(),
              onOpenEditor: () => _openAudioEditor(),
              onOpenPreset: (preset) => _openConvert(preset: preset),
              onOpenFormat: (fmt) => _openConvert(format: fmt),
              onOpenQueue: _openQueue,
              onOpenLibrary: () => _selectTab(4),
              onOpenSettings: _openSettings,
            ),
            VideoSectionScreen(
              key: _videoKey,
              onEditAudio: (asset) => _openAudioEditor(asset: asset),
              onEditMetadata: (asset) => _openAudioMetadata(asset: asset),
              onJobsEnqueued: _openQueue,
            ),
            AudioSectionScreen(
              key: _audioKey,
              onConvertInStudio: (path) => _openConvert(filePaths: [path]),
            ),
            ToolsSectionScreen(
              key: _toolsKey,
              onOpenTrimmer: (path) => _openAudioEditor(filePath: path),
              onOpenMetadata: () => _openAudioMetadata(),
            ),
            MediaBrowserScreen(
              key: _libraryKey,
              embeddedInShell: true,
              onConvertAssets: (assets) => _openConvert(assets: assets),
              onEditAudio: (asset) => _openAudioEditor(asset: asset),
              onEditMetadata: (asset) => _openAudioMetadata(asset: asset),
            ),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (currentAudioPath != null && playerService != null)
              _MiniAudioBar(
                filePath: currentAudioPath,
                asset: currentAsset,
                playerService: playerService,
                onOpenPlayer: () => AudioPlayerScreen.open(
                  context,
                  filePath: currentAudioPath,
                  asset: currentAsset,
                ),
              ),
            NavigationBar(
              selectedIndex: _currentIndex,
              onDestinationSelected: _selectTab,
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home_rounded),
                  label: 'Home',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.video_library_outlined),
                  selectedIcon: Icon(Icons.video_library_rounded),
                  label: 'Video',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.music_note_outlined),
                  selectedIcon: Icon(Icons.music_note_rounded),
                  label: 'Audio',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: activeCount > 0,
                    label: Text('$activeCount'),
                    child: const Icon(Icons.build_outlined),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: activeCount > 0,
                    label: Text('$activeCount'),
                    child: const Icon(Icons.build_rounded),
                  ),
                  label: 'Tools',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.folder_outlined),
                  selectedIcon: Icon(Icons.folder_rounded),
                  label: 'Library',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniAudioBar extends StatelessWidget {
  final String filePath;
  final MediaAsset? asset;
  final AudioPlayerService playerService;
  final VoidCallback onOpenPlayer;

  const _MiniAudioBar({
    required this.filePath,
    this.asset,
    required this.playerService,
    required this.onOpenPlayer,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = asset?.embeddedTags.title?.trim().isNotEmpty == true
        ? asset!.embeddedTags.title!
        : (asset?.displayName ?? p.basenameWithoutExtension(filePath));
    return StreamBuilder<bool>(
      stream: playerService.player.playingStream,
      initialData: playerService.player.playing,
      builder: (context, snap) {
        final isPlaying = snap.data ?? false;
        return Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: onOpenPlayer,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<Duration>(
                  stream: playerService.player.positionStream,
                  initialData: playerService.player.position,
                  builder: (context, posSnap) {
                    final total = playerService.player.duration?.inMilliseconds ?? 0;
                    final pos = posSnap.data?.inMilliseconds ?? 0;
                    final frac = total > 0 ? (pos / total).clamp(0.0, 1.0) : 0.0;
                    return LinearProgressIndicator(
                      value: frac,
                      minHeight: 2.5,
                      backgroundColor: theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      Icon(Icons.music_note_rounded, color: theme.colorScheme.primary, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                            if (asset?.embeddedTags.artist != null &&
                                asset!.embeddedTags.artist!.isNotEmpty)
                              Text(
                                asset!.embeddedTags.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: isPlaying ? 'Pause' : 'Play',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        onPressed: () => isPlaying ? playerService.pause() : playerService.play(),
                      ),
                      IconButton(
                        tooltip: 'Stop & Close Mini Player',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: playerService.stop,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
