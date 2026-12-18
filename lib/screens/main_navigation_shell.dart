import 'dart:async';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../models/app_info.dart';
import '../models/conversion_config.dart';
import '../services/android_integration_service.dart';
import '../services/audio_player_service.dart';
import '../services/github_update_service.dart';
import '../services/job_queue_service.dart';
import '../utils/app_transitions.dart';
import 'active_jobs_screen.dart';
import 'audio_player_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'settings_screen.dart';
import 'studio_screen.dart';

class MainNavigationShell extends StatefulWidget {
  final int initialIndex;

  const MainNavigationShell({super.key, this.initialIndex = 0});

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell> {
  late int _currentIndex;
  int _requestSeq = 1;
  StudioLaunchRequest? _studioRequest;
  StreamSubscription<List<String>>? _sharedSub;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _setupAndroidIntegration();
  }

  Future<void> _setupAndroidIntegration() async {
    final integration = AndroidIntegrationService();
    await integration.requestEssentialPermissions();
    final initialShared = await integration.initAndConsumeInitialSharedFiles();
    if (initialShared.isNotEmpty && mounted) {
      _launchStudio(mode: StudioSubMode.convert, filePaths: initialShared);
    }

    _sharedSub = integration.sharedFilesStream.listen((paths) {
      if (paths.isNotEmpty && mounted) {
        _launchStudio(mode: StudioSubMode.convert, filePaths: paths);
      }
    });
  }

  @override
  void dispose() {
    _sharedSub?.cancel();
    super.dispose();
  }

  void _launchStudio({
    required StudioSubMode mode,
    List<String> filePaths = const [],
    ConversionPreset? preset,
    AudioFormat? format,
  }) {
    setState(() {
      _requestSeq++;
      _studioRequest = StudioLaunchRequest(
        requestId: _requestSeq,
        mode: mode,
        filePaths: filePaths,
        preset: preset,
        format: format,
      );
      _currentIndex = 1;
    });
  }

  void _openSettings() {
    Navigator.of(context).push(
      AppTransitions.slideFadeRoute(const SettingsScreen()),
    );
  }

  static const List<String> _tabTitles = [
    'V2A Studio',
    'Conversion & Editing Studio',
    'Batch Queue',
    'Audio Library',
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

    return Scaffold(
      appBar: AppBar(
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
            onOpenConvert: () => _launchStudio(mode: StudioSubMode.convert),
            onOpenEditor: () => _launchStudio(mode: StudioSubMode.editor),
            onOpenPreset: (preset) =>
                _launchStudio(mode: StudioSubMode.convert, preset: preset),
            onOpenFormat: (fmt) =>
                _launchStudio(mode: StudioSubMode.convert, format: fmt),
            onOpenQueue: () => setState(() => _currentIndex = 2),
            onOpenLibrary: () => setState(() => _currentIndex = 3),
            onOpenSettings: _openSettings,
          ),
          StudioScreen(
            launchRequest: _studioRequest,
            onJobsEnqueued: () => setState(() => _currentIndex = 2),
          ),
          const ActiveJobsScreen(embeddedInShell: true),
          LibraryScreen(
            embeddedInShell: true,
            onEditAudioInStudio: (path) =>
                _launchStudio(mode: StudioSubMode.editor, filePaths: [path]),
            onEditTagsInStudio: (path) =>
                _launchStudio(mode: StudioSubMode.tags, filePaths: [path]),
            onConvertInStudio: (path) =>
                _launchStudio(mode: StudioSubMode.convert, filePaths: [path]),
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (currentAudioPath != null && playerService != null)
            _MiniAudioBar(
              filePath: currentAudioPath,
              playerService: playerService,
              onOpenPlayer: () {
                Navigator.of(context).push(
                  AppTransitions.slideFadeRoute(
                    AudioPlayerScreen(filePath: currentAudioPath),
                  ),
                );
              },
            ),
          NavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Studio',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: activeCount > 0,
                  label: Text('$activeCount'),
                  child: const Icon(Icons.layers_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: activeCount > 0,
                  label: Text('$activeCount'),
                  child: const Icon(Icons.layers_rounded),
                ),
                label: 'Queue',
              ),
              const NavigationDestination(
                icon: Icon(Icons.library_music_outlined),
                selectedIcon: Icon(Icons.library_music_rounded),
                label: 'Library',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniAudioBar extends StatelessWidget {
  final String filePath;
  final AudioPlayerService playerService;
  final VoidCallback onOpenPlayer;

  const _MiniAudioBar({
    required this.filePath,
    required this.playerService,
    required this.onOpenPlayer,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<bool>(
      stream: playerService.player.playingStream,
      initialData: playerService.player.playing,
      builder: (context, snap) {
        final isPlaying = snap.data ?? false;
        return Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: onOpenPlayer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.music_note_rounded, color: theme.colorScheme.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      p.basenameWithoutExtension(filePath),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                    onPressed: () => isPlaying ? playerService.pause() : playerService.play(),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: playerService.stop,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
