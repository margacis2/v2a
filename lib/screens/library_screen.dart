import 'dart:async';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../models/library_models.dart';
import '../services/audio_library_service.dart';
import '../services/audio_player_service.dart';
import '../services/database_service.dart';
import '../services/media_repository.dart';
import '../services/media_storage_bridge.dart';
import '../services/output_manager.dart';
import '../utils/app_transitions.dart';
import 'audio_player_screen.dart';

enum _LibraryTabMode { all, recent, playlists, duplicates }

class LibraryScreen extends StatefulWidget {
  final bool embeddedInShell;
  final ValueChanged<String>? onEditAudioInStudio;
  final ValueChanged<String>? onEditTagsInStudio;
  final ValueChanged<String>? onConvertInStudio;

  const LibraryScreen({
    super.key,
    this.embeddedInShell = false,
    this.onEditAudioInStudio,
    this.onEditTagsInStudio,
    this.onConvertInStudio,
  });

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen> {
  final AudioLibraryService _library = AudioLibraryService();
  final DatabaseService _db = DatabaseService();
  final TextEditingController _searchController = TextEditingController();

  _LibraryTabMode _subMode = _LibraryTabMode.all;
  List<AudioLibraryItem> _allItems = [];
  List<AudioPlaylist> _playlists = [];
  List<DuplicateAudioGroup> _duplicates = [];

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isScanningDuplicates = false;
  String? _loadError;
  int _displayLimit = 60;
  int _lastRepoAudioCount = -1;
  String? _selectedFormat;
  LibrarySortOption _sortBy = LibrarySortOption.dateNewest;
  bool _multiSelect = false;
  final Set<String> _selectedPaths = {};
  Timer? _repoDebounce;
  late final VoidCallback _repoListener;

  @override
  void initState() {
    super.initState();
    _repoListener = () {
      if (!mounted) return;
      final audioCount = MediaRepository().audios.length;
      if (audioCount == _lastRepoAudioCount && _allItems.isNotEmpty) return;
      _repoDebounce?.cancel();
      _repoDebounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted) _refreshLibrary(computeDuplicates: false);
      });
    };
    MediaRepository().addListener(_repoListener);
    _refreshLibrary(computeDuplicates: false);
  }

  @override
  void dispose() {
    _repoDebounce?.cancel();
    MediaRepository().removeListener(_repoListener);
    _searchController.dispose();
    super.dispose();
  }

  bool handleBack() {
    if (_multiSelect) {
      setState(() {
        _multiSelect = false;
        _selectedPaths.clear();
      });
      return true;
    }
    if (_searchController.text.isNotEmpty) {
      setState(() => _searchController.clear());
      return true;
    }
    if (_selectedFormat != null) {
      setState(() => _selectedFormat = null);
      return true;
    }
    if (_subMode != _LibraryTabMode.all) {
      setState(() => _subMode = _LibraryTabMode.all);
      return true;
    }
    return false;
  }

  Future<void> _refreshLibrary({
    bool probeAll = false,
    bool computeDuplicates = false,
  }) async {
    if (_isRefreshing) return;
    _isRefreshing = true;
    if (mounted && _allItems.isEmpty) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    try {
      final items = await _library.loadLibrary(probeDetails: probeAll);
      final playlists = await _db.getPlaylists();
      _lastRepoAudioCount = MediaRepository().audios.length;
      if (!mounted) return;
      setState(() {
        _allItems = items;
        _playlists = playlists;
        _isLoading = false;
        _loadError = null;
      });

      if (computeDuplicates || _subMode == _LibraryTabMode.duplicates) {
        await _scanDuplicatesAsync();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = 'Failed to load audio library: $e';
      });
    } finally {
      _isRefreshing = false;
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _scanDuplicatesAsync() async {
    if (_isScanningDuplicates || _allItems.isEmpty) return;
    setState(() => _isScanningDuplicates = true);
    try {
      final dupes = await _library.findDuplicates(_allItems);
      if (mounted) {
        setState(() => _duplicates = dupes);
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isScanningDuplicates = false);
      }
    }
  }

  List<AudioLibraryItem> _filteredItems() {
    var source = _allItems;
    if (_subMode == _LibraryTabMode.recent) {
      source = _allItems.where((i) => i.lastPlayedAt != null).toList()
        ..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
      if (_searchController.text.isEmpty && _selectedFormat == null) {
        return source;
      }
    }
    return _library.filterAndSort(
      source,
      query: _searchController.text,
      formatFilter: _selectedFormat ?? 'ALL',
      sort: _sortBy,
    );
  }

  Future<void> _selectInRepo(String pathOrUri) async {
    final repo = MediaRepository();
    final asset = await repo.importUriOrPath(
      contentUri: pathOrUri,
      filePath: pathOrUri.startsWith('content://') ? null : pathOrUri,
      analyzeNow: false,
    );
    if (asset != null) {
      await repo.setActiveAsset(asset);
    }
  }

  Future<void> _playItem(AudioLibraryItem item, List<AudioLibraryItem> contextList) async {
    final paths = contextList.map((e) => e.filePath).toList();
    final idx = paths.indexOf(item.filePath);
    final ok = await AudioPlayerService().setPlaylist(
      paths,
      initialIndex: idx >= 0 ? idx : 0,
    );
    if (ok && mounted) {
      await AudioPlayerScreen.open(context, filePath: item.filePath);
      _refreshLibrary();
    }
  }

  Future<void> _showDetails(AudioLibraryItem item) async {
    final detailed = await _library.inspectItemDetails(item);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(detailed.fileName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow('Format', detailed.format),
              _detailRow('Codec', detailed.codec.toUpperCase()),
              _detailRow('Duration', detailed.formattedDuration),
              _detailRow('Size', detailed.formattedSize),
              _detailRow('Sample Rate', '${detailed.sampleRateHz} Hz'),
              _detailRow('Channels', '${detailed.channels} ch'),
              _detailRow('Bitrate', detailed.bitrateKbps > 0 ? '${detailed.bitrateKbps} kbps' : 'Lossless / VBR'),
              if (detailed.title != null) _detailRow('Title', detailed.title!),
              if (detailed.artist != null) _detailRow('Artist', detailed.artist!),
              if (detailed.album != null) _detailRow('Album', detailed.album!),
              const SizedBox(height: 8),
              SelectableText(detailed.filePath, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(width: 12),
          Flexible(child: Text(v, textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }

  Future<void> _renameItem(AudioLibraryItem item) async {
    final controller = TextEditingController(text: p.basenameWithoutExtension(item.fileName));
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Audio File'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'New name',
            suffixText: p.extension(item.fileName),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (newName != null && newName.isNotEmpty) {
      final renamed = await _library.renameFile(item, newName);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(renamed != null ? 'Renamed to ${p.basename(renamed)}' : 'Could not rename file'),
          ),
        );
        await _refreshLibrary();
      }
    }
  }

  Future<void> _addToPlaylistPrompt(AudioLibraryItem item) async {
    final controller = TextEditingController();
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add to Playlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._playlists.map(
              (pl) => ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(pl.name),
                subtitle: Text('${pl.tracks.length} tracks'),
                onTap: () => Navigator.pop(ctx, pl.name),
              ),
            ),
            const Divider(),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'Or create new playlist',
                hintText: 'e.g. Workout Mix',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) Navigator.pop(ctx, name);
            },
            child: const Text('Create & Add'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (chosen != null && chosen.isNotEmpty) {
      await _db.addTrackToPlaylist(
        playlistName: chosen,
        filePath: item.filePath,
        title: item.displayTitle,
        artist: item.artist ?? '',
        durationMs: item.durationMs,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added to "$chosen"')),
        );
        await _refreshLibrary();
      }
    }
  }

  Future<void> _createPlaylistDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Playlist Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (name != null && name.isNotEmpty) {
      await _db.createPlaylist(name);
      await _refreshLibrary();
    }
  }

  Future<void> _deleteBulkSelected() async {
    final targets = _allItems.where((i) => _selectedPaths.contains(i.filePath)).toList();
    if (targets.isEmpty) return;
    bool deleteDisk = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Remove Audio Files?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Selected ${targets.length} audio file(s).'),
              const SizedBox(height: 10),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteDisk,
                onChanged: (v) => setDialogState(() => deleteDisk = v ?? true),
                title: const Text('Delete physical media files from device'),
                subtitle: const Text('Uncheck to remove from V2A Library index only'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: deleteDisk ? Theme.of(ctx).colorScheme.error : null,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(deleteDisk ? 'Delete Files' : 'Remove from Library'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await _library.deleteItemsBulk(targets, deleteFilesFromDisk: deleteDisk);
      if (mounted) {
        setState(() {
          _selectedPaths.clear();
          _multiSelect = false;
        });
        await _refreshLibrary(computeDuplicates: false);
      }
    }
  }

  Future<void> _organizeLibrary() async {
    final baseDir = await OutputManager().getActiveOutputDirectory();
    final moved = await _library.organizeByFormat(baseDir.path, _allItems);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Organized $moved file(s) into format folders.')),
      );
      await _refreshLibrary();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = _filteredItems();
    final formatsPresent = _allItems.map((e) => e.format).toSet().toList()..sort();

    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: SegmentedButton<_LibraryTabMode>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: _LibraryTabMode.all, label: Text('All', style: TextStyle(fontSize: 11))),
              const ButtonSegment(value: _LibraryTabMode.recent, label: Text('Recent', style: TextStyle(fontSize: 11))),
              const ButtonSegment(value: _LibraryTabMode.playlists, label: Text('Playlists', style: TextStyle(fontSize: 11))),
              ButtonSegment(
                value: _LibraryTabMode.duplicates,
                label: Text(
                  _duplicates.isEmpty ? 'Dupes' : 'Dupes (${_duplicates.length})',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
            selected: {_subMode},
            onSelectionChanged: (s) {
              setState(() => _subMode = s.first);
              if (s.first == _LibraryTabMode.duplicates) {
                _scanDuplicatesAsync();
              }
            },
          ),
        ),

        if (_subMode == _LibraryTabMode.all || _subMode == _LibraryTabMode.recent) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Search tracks, artists, codec...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      isDense: true,
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<LibrarySortOption>(
                  icon: const Icon(Icons.sort_rounded),
                  tooltip: 'Sort',
                  onSelected: (opt) => setState(() => _sortBy = opt),
                  itemBuilder: (_) => LibrarySortOption.values
                      .map((o) => PopupMenuItem(value: o, child: Text(o.label)))
                      .toList(),
                ),
                IconButton(
                  tooltip: 'Library Actions',
                  icon: Icon(_multiSelect ? Icons.checklist_rtl_rounded : Icons.more_vert_rounded),
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      showDragHandle: true,
                      builder: (ctx) => SafeArea(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ListTile(
                              leading: const Icon(Icons.checklist_rounded),
                              title: Text(_multiSelect ? 'Exit Multi-Select' : 'Select Multiple for Bulk Delete'),
                              onTap: () {
                                Navigator.pop(ctx);
                                setState(() {
                                  _multiSelect = !_multiSelect;
                                  _selectedPaths.clear();
                                });
                              },
                            ),
                            ListTile(
                              leading: const Icon(Icons.drive_file_move_outline),
                              title: const Text('Organize Library by Format Folders'),
                              onTap: () {
                                Navigator.pop(ctx);
                                _organizeLibrary();
                              },
                            ),
                            ListTile(
                              leading: const Icon(Icons.analytics_outlined),
                              title: const Text('Inspect Codecs for All Files'),
                              onTap: () {
                                Navigator.pop(ctx);
                                _refreshLibrary(probeAll: true);
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (formatsPresent.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: const Text('All', style: TextStyle(fontSize: 11)),
                      selected: _selectedFormat == null,
                      onSelected: (_) => setState(() => _selectedFormat = null),
                    ),
                  ),
                  ...formatsPresent.map(
                    (fmt) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(fmt, style: const TextStyle(fontSize: 11)),
                        selected: _selectedFormat == fmt,
                        onSelected: (_) => setState(() => _selectedFormat = fmt),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_multiSelect)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Text('${_selectedPaths.length} selected', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (_selectedPaths.length == items.length && items.isNotEmpty) {
                          _selectedPaths.clear();
                        } else {
                          _selectedPaths
                            ..clear()
                            ..addAll(items.map((e) => e.filePath));
                        }
                      });
                    },
                    child: Text(
                      _selectedPaths.length == items.length && items.isNotEmpty ? 'Clear' : 'Select All',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  const Spacer(),
                  if (_selectedPaths.isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: _deleteBulkSelected,
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Delete'),
                    ),
                ],
              ),
            ),
        ],

        ListenableBuilder(
          listenable: MediaRepository(),
          builder: (context, _) {
            final repo = MediaRepository();
            if (!repo.isScanning && repo.loadState != MediaLibraryLoadState.error) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  if (repo.isScanning)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  if (repo.isScanning) const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      repo.isScanning
                          ? repo.loadState.label
                          : (repo.lastScanError ?? 'Library scan notice'),
                      style: TextStyle(
                        fontSize: 11,
                        color: repo.loadState == MediaLibraryLoadState.error
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),

        Expanded(
          child: _isLoading && _allItems.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : (_loadError != null && _allItems.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline_rounded, size: 42, color: theme.colorScheme.error),
                            const SizedBox(height: 8),
                            Text(_loadError!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              onPressed: () => _refreshLibrary(),
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _buildTabContent(theme, items)),
        ),
      ],
    );

    if (widget.embeddedInShell) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Audio Library')),
      body: body,
    );
  }

  Widget _buildTabContent(ThemeData theme, List<AudioLibraryItem> items) {
    switch (_subMode) {
      case _LibraryTabMode.all:
      case _LibraryTabMode.recent:
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.music_off_rounded, size: 46, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(height: 10),
                  Text(
                    _subMode == _LibraryTabMode.recent
                        ? 'No recently played tracks yet.'
                        : 'Your audio library is empty.',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final imported = await MediaRepository().importViaSaf(
                        allowMultiple: true,
                        mimeTypes: const ['audio/*'],
                      );
                      if (imported.isNotEmpty) {
                        await _refreshLibrary();
                      }
                    },
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: const Text('Import Audio (SAF)'),
                  ),
                ],
              ),
            ),
          );
        }
        final visibleCount = items.length > _displayLimit ? _displayLimit : items.length;
        return RefreshIndicator(
          onRefresh: () async {
            await MediaRepository().syncDeviceAndOutputLibraries(forceRestart: true);
            await _refreshLibrary();
          },
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
            itemCount: visibleCount + (items.length > visibleCount ? 1 : 0),
            itemBuilder: (ctx, idx) {
              if (idx >= visibleCount) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _displayLimit += 60),
                      child: Text('Load More (${items.length - visibleCount} remaining)'),
                    ),
                  ),
                );
              }
              final item = items[idx];
              return Card(
                elevation: 0,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55)),
                ),
                child: ListTile(
                  leading: _multiSelect
                      ? Checkbox(
                          value: _selectedPaths.contains(item.filePath),
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedPaths.add(item.filePath);
                              } else {
                                _selectedPaths.remove(item.filePath);
                              }
                            });
                          },
                        )
                      : CircleAvatar(
                          backgroundColor: theme.colorScheme.primaryContainer,
                          child: Text(
                            item.format,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                  title: Text(
                    item.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${item.formattedDuration} • ${item.formattedSize} • ${item.codec.toUpperCase()}'
                    '${item.artist != null && item.artist!.isNotEmpty ? ' • ${item.artist}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) async {
                      switch (action) {
                        case 'details':
                          await _showDetails(item);
                          break;
                        case 'edit':
                          await _selectInRepo(item.filePath);
                          widget.onEditAudioInStudio?.call(item.filePath);
                          break;
                        case 'tags':
                          await _selectInRepo(item.filePath);
                          widget.onEditTagsInStudio?.call(item.filePath);
                          break;
                        case 'convert':
                          await _selectInRepo(item.filePath);
                          widget.onConvertInStudio?.call(item.filePath);
                          break;
                        case 'playlist':
                          await _addToPlaylistPrompt(item);
                          break;
                        case 'rename':
                          await _renameItem(item);
                          break;
                        case 'share':
                          var sharePath = item.filePath;
                          if (sharePath.startsWith('content://')) {
                            final temp = await MediaStorageBridge().copyContentUriToTemp(
                              sharePath,
                              fileNameHint: item.fileName,
                            );
                            if (temp != null) sharePath = temp;
                          }
                          if (!sharePath.startsWith('content://')) {
                            await SharePlus.instance.share(
                              ShareParams(files: [XFile(sharePath)]),
                            );
                          }
                          break;
                        case 'delete':
                          await _library.deleteItemsBulk([item]);
                          await _refreshLibrary();
                          break;
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'details', child: Text('File Details')),
                      PopupMenuItem(value: 'edit', child: Text('Open in Waveform Editor')),
                      PopupMenuItem(value: 'tags', child: Text('Edit Metadata Tags')),
                      PopupMenuItem(value: 'convert', child: Text('Convert Format')),
                      PopupMenuItem(value: 'playlist', child: Text('Add to Playlist')),
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'share', child: Text('Share')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                  onTap: _multiSelect
                      ? () {
                          setState(() {
                            if (_selectedPaths.contains(item.filePath)) {
                              _selectedPaths.remove(item.filePath);
                            } else {
                              _selectedPaths.add(item.filePath);
                            }
                          });
                        }
                      : () => _playItem(item, items),
                ),
              );
            },
          ),
        );

      case _LibraryTabMode.playlists:
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
          children: [
            FilledButton.tonalIcon(
              onPressed: _createPlaylistDialog,
              icon: const Icon(Icons.playlist_add_rounded),
              label: const Text('Create Playlist'),
            ),
            const SizedBox(height: 12),
            if (_playlists.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No playlists created yet.')),
              )
            else
              ..._playlists.map(
                (pl) => Card(
                  elevation: 0,
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
                  ),
                  child: ExpansionTile(
                    title: Text(pl.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    subtitle: Text('${pl.tracks.length} track(s)', style: const TextStyle(fontSize: 12)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (pl.tracks.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () async {
                              final ok = await AudioPlayerService().setPlaylist(
                                pl.tracks.map((t) => t.filePath).toList(),
                              );
                              if (ok && mounted) {
                                Navigator.of(context).push(
                                  AppTransitions.slideFadeRoute(
                                    AudioPlayerScreen(filePath: pl.tracks.first.filePath),
                                  ),
                                );
                              }
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 20),
                          onPressed: () async {
                            await _db.deletePlaylist(pl.name);
                            await _refreshLibrary();
                          },
                        ),
                      ],
                    ),
                    children: pl.tracks
                        .map(
                          (t) => ListTile(
                            dense: true,
                            title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: IconButton(
                              icon: const Icon(Icons.remove_circle_outline, size: 18),
                              onPressed: () async {
                                await _db.removeTrackFromPlaylist(t.id);
                                await _refreshLibrary();
                              },
                            ),
                            onTap: () => AudioPlayerService().playSingleFile(t.filePath),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
          ],
        );

      case _LibraryTabMode.duplicates:
        if (_duplicates.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('No duplicate audio files detected in library.'),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
          itemCount: _duplicates.length,
          itemBuilder: (ctx, i) {
            final grp = _duplicates[i];
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(grp.reason, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                    const SizedBox(height: 6),
                    ...grp.items.map(
                      (item) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.fileName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        subtitle: Text(item.formattedSize, style: const TextStyle(fontSize: 11)),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            await _library.deleteItemsBulk([item]);
                            await _refreshLibrary();
                          },
                        ),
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
}
