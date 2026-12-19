import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../models/media_asset.dart';
import '../services/audio_player_service.dart';
import '../services/media_repository.dart';
import '../services/media_storage_bridge.dart';
import '../utils/app_transitions.dart';
import '../widgets/permission_gate_card.dart';
import 'audio_player_screen.dart';
import 'media_details_screen.dart';
import 'video_player_screen.dart';

enum _BrowserViewFilter { all, videos, audio, recent, folders }

/// Full-featured in-app media library browser backed by MediaRepository (MediaStore + SAF + SQLite).
class MediaBrowserScreen extends StatefulWidget {
  final MediaCategory? lockedCategory;
  final bool embeddedInShell;
  final ValueChanged<List<MediaAsset>>? onConvertAssets;
  final ValueChanged<MediaAsset>? onEditAudio;
  final ValueChanged<MediaAsset>? onEditMetadata;

  const MediaBrowserScreen({
    super.key,
    this.lockedCategory,
    this.embeddedInShell = true,
    this.onConvertAssets,
    this.onEditAudio,
    this.onEditMetadata,
  });

  @override
  State<MediaBrowserScreen> createState() => MediaBrowserScreenState();
}

class MediaBrowserScreenState extends State<MediaBrowserScreen> {
  final TextEditingController _searchController = TextEditingController();

  late _BrowserViewFilter _filter;
  MediaLibrarySort _sort = MediaLibrarySort.modifiedDesc;
  String? _activeFolderName;
  bool _isGridView = false;
  bool _isMultiSelect = false;
  final Set<String> _selectedIds = {};
  final Set<String> _thumbRequested = {};

  @override
  void initState() {
    super.initState();
    if (widget.lockedCategory == MediaCategory.video) {
      _filter = _BrowserViewFilter.videos;
    } else if (widget.lockedCategory == MediaCategory.audio) {
      _filter = _BrowserViewFilter.audio;
    } else {
      _filter = _BrowserViewFilter.all;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Hierarchical Android Back button handler inside MediaBrowser.
  bool handleBack() {
    if (_isMultiSelect) {
      setState(() {
        _isMultiSelect = false;
        _selectedIds.clear();
      });
      return true;
    }
    if (_activeFolderName != null) {
      setState(() => _activeFolderName = null);
      return true;
    }
    if (_searchController.text.isNotEmpty) {
      setState(() => _searchController.clear());
      return true;
    }
    if (widget.lockedCategory == null && _filter != _BrowserViewFilter.all) {
      setState(() => _filter = _BrowserViewFilter.all);
      return true;
    }
    if (widget.lockedCategory == MediaCategory.video &&
        _filter != _BrowserViewFilter.videos) {
      setState(() => _filter = _BrowserViewFilter.videos);
      return true;
    }
    if (widget.lockedCategory == MediaCategory.audio &&
        _filter != _BrowserViewFilter.audio) {
      setState(() => _filter = _BrowserViewFilter.audio);
      return true;
    }
    return false;
  }

  List<MediaAsset> _visibleAssets(MediaRepository repo) {
    MediaCategory? category = widget.lockedCategory;
    if (category == null) {
      if (_filter == _BrowserViewFilter.videos) category = MediaCategory.video;
      if (_filter == _BrowserViewFilter.audio) category = MediaCategory.audio;
    }

    final recentOnly = _filter == _BrowserViewFilter.recent;
    return repo.filterAndSort(
      category: category,
      folderName: _activeFolderName,
      query: _searchController.text,
      sort: _sort,
      recentOnly: recentOnly,
    );
  }

  void _ensureThumbLazy(MediaAsset asset, MediaRepository repo) {
    if (!asset.isVideo) return;
    if (asset.thumbnailPath != null && File(asset.thumbnailPath!).existsSync()) {
      return;
    }
    if (_thumbRequested.contains(asset.id)) return;
    _thumbRequested.add(asset.id);
    repo.ensureThumbnail(asset);
  }

  Future<void> _openAssetPrimary(MediaAsset asset, List<MediaAsset> contextList) async {
    final repo = MediaRepository();
    await repo.setActiveAsset(asset);
    if (!mounted) return;

    if (asset.isVideo) {
      final videos = contextList.where((a) => a.isVideo).toList();
      final list = videos.isEmpty ? [asset] : videos;
      final idx = list.indexWhere((a) => a.id == asset.id);
      await Navigator.of(context).push(
        AppTransitions.slideFadeRoute(
          VideoPlayerScreen(
            playlist: list,
            initialIndex: idx >= 0 ? idx : 0,
            onConvertToAudio: (a) => widget.onConvertAssets?.call([a]),
            onEditAudio: (a) => widget.onEditAudio?.call(a),
            onEditMetadata: (a) => widget.onEditMetadata?.call(a),
          ),
        ),
      );
    } else {
      final audios = contextList.where((a) => a.isAudio).toList();
      final list = audios.isEmpty ? [asset] : audios;
      final idx = list.indexWhere((a) => a.id == asset.id);
      final ok = await AudioPlayerService().setAssetQueue(
        list,
        initialIndex: idx >= 0 ? idx : 0,
      );
      if (ok && mounted) {
        await AudioPlayerScreen.open(
          context,
          filePath: asset.executableInputRef,
          asset: asset,
        );
      }
    }
  }

  Future<void> _openAssetDetails(MediaAsset asset) async {
    await MediaRepository().setActiveAsset(asset);
    if (!mounted) return;
    await Navigator.of(context).push(
      AppTransitions.slideFadeRoute(
        MediaDetailsScreen(
          asset: asset,
          onConvert: () {
            Navigator.of(context).pop();
            widget.onConvertAssets?.call([asset]);
          },
          onEditAudio: () {
            Navigator.of(context).pop();
            widget.onEditAudio?.call(asset);
          },
          onEditMetadata: () {
            Navigator.of(context).pop();
            widget.onEditMetadata?.call(asset);
          },
          onPlay: () {
            Navigator.of(context).pop();
            _openAssetPrimary(asset, [asset]);
          },
        ),
      ),
    );
  }

  Future<void> _importViaSaf(MediaRepository repo) async {
    final mimeTypes = widget.lockedCategory == MediaCategory.video
        ? const ['video/*']
        : (widget.lockedCategory == MediaCategory.audio
            ? const ['audio/*']
            : const ['video/*', 'audio/*']);
    final imported = await repo.importViaSaf(
      allowMultiple: true,
      mimeTypes: mimeTypes,
    );
    if (!mounted) return;
    if (imported.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported ${imported.length} file(s) into Media Library')),
      );
    }
  }

  Future<void> _shareAssets(List<MediaAsset> assets) async {
    final paths = <String>[];
    for (final a in assets) {
      if (a.filePath != null &&
          !a.filePath!.startsWith('content://') &&
          await File(a.filePath!).exists()) {
        paths.add(a.filePath!);
      } else if (a.contentUri.startsWith('content://')) {
        final temp = await MediaStorageBridge().copyContentUriToTemp(
          a.contentUri,
          fileNameHint: a.displayName,
        );
        if (temp != null) paths.add(temp);
      }
    }
    if (paths.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Selected media is unavailable for sharing.')),
        );
      }
      return;
    }
    await SharePlus.instance.share(
      ShareParams(files: paths.map((p) => XFile(p)).toList()),
    );
  }

  Future<void> _confirmRemoveSelected(MediaRepository repo, List<MediaAsset> allVisible) async {
    final selected = allVisible.where((a) => _selectedIds.contains(a.id)).toList();
    if (selected.isEmpty) return;

    bool deleteDisk = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Remove ${selected.length} Item(s)?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Removes selected items from V2A’s media library index so they do not reappear on rescan.',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteDisk,
                onChanged: (v) => setDialogState(() => deleteDisk = v ?? false),
                title: const Text('Also delete physical media files from device'),
                subtitle: const Text('Prompts Android confirmation for MediaStore items when needed'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: deleteDisk ? Theme.of(ctx).colorScheme.error : null,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(deleteDisk ? 'Delete Files' : 'Remove from Library'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    final res = await repo.deleteAssets(
      selected,
      scope: deleteDisk ? DeleteScope.physicalFile : DeleteScope.libraryIndexOnly,
    );
    if (mounted) {
      setState(() {
        _isMultiSelect = false;
        _selectedIds.clear();
      });
      if (res.errorMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage!)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: MediaRepository(),
      builder: (context, _) {
        final repo = MediaRepository();
        final visible = _visibleAssets(repo);
        final folders = repo.folders.where((f) {
          if (widget.lockedCategory == MediaCategory.video) return f.videoCount > 0;
          if (widget.lockedCategory == MediaCategory.audio) return f.audioCount > 0;
          return f.totalCount > 0;
        }).toList();

        final showFoldersList =
            _filter == _BrowserViewFilter.folders && _activeFolderName == null;

        final filterOptions = <_BrowserViewFilter>[
          if (widget.lockedCategory == null) _BrowserViewFilter.all,
          if (widget.lockedCategory == null || widget.lockedCategory == MediaCategory.video)
            _BrowserViewFilter.videos,
          if (widget.lockedCategory == null || widget.lockedCategory == MediaCategory.audio)
            _BrowserViewFilter.audio,
          _BrowserViewFilter.recent,
          _BrowserViewFilter.folders,
        ];

        final content = Column(
          children: [
            if (!kIsWeb && Platform.isAndroid && !repo.permissionStatus.isFullAccess)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: PermissionGateCard(
                  status: repo.permissionStatus,
                  compact: true,
                  onGrantPressed: () => repo.requestMediaPermissions(),
                  onOpenSettings: () => repo.openPermissionSettings(),
                  onImportSaf: () => _importViaSaf(repo),
                ),
              ),

            // Category / View Filter Strip + Import + Refresh + Grid/List
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: filterOptions.map((opt) {
                          final label = switch (opt) {
                            _BrowserViewFilter.all => 'All (${repo.allAssets.length})',
                            _BrowserViewFilter.videos => 'Videos (${repo.videos.length})',
                            _BrowserViewFilter.audio => 'Audio (${repo.audios.length})',
                            _BrowserViewFilter.recent => 'Recent',
                            _BrowserViewFilter.folders => _activeFolderName == null
                                ? 'Folders (${folders.length})'
                                : 'Folder: $_activeFolderName',
                          };
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(label, style: const TextStyle(fontSize: 11)),
                              selected: _filter == opt,
                              onSelected: (_) {
                                setState(() {
                                  _filter = opt;
                                  if (opt != _BrowserViewFilter.folders) {
                                    _activeFolderName = null;
                                  }
                                });
                              },
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Import File (SAF)',
                    icon: const Icon(Icons.file_open_outlined, size: 20),
                    onPressed: () => _importViaSaf(repo),
                  ),
                  IconButton(
                    tooltip: _isGridView ? 'List view' : 'Grid view',
                    icon: Icon(_isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 20),
                    onPressed: () => setState(() => _isGridView = !_isGridView),
                  ),
                  IconButton(
                    tooltip: 'Refresh library',
                    icon: repo.isScanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: repo.isScanning
                        ? null
                        : () => repo.syncDeviceAndOutputLibraries(validateExisting: true),
                  ),
                ],
              ),
            ),

            // Search, Sort & Multi-Select Row
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search files, codecs, artists, folders...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<MediaLibrarySort>(
                    tooltip: 'Sort media',
                    icon: const Icon(Icons.sort_rounded),
                    onSelected: (s) => setState(() => _sort = s),
                    itemBuilder: (_) => MediaLibrarySort.values
                        .map(
                          (s) => PopupMenuItem(
                            value: s,
                            child: Row(
                              children: [
                                Icon(
                                  _sort == s ? Icons.check_rounded : Icons.circle_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 8),
                                Text(s.label, style: const TextStyle(fontSize: 13)),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  IconButton(
                    tooltip: _isMultiSelect ? 'Exit Multi-Select' : 'Multi-Select',
                    icon: Icon(
                      _isMultiSelect ? Icons.checklist_rtl_rounded : Icons.checklist_rounded,
                      color: _isMultiSelect ? theme.colorScheme.primary : null,
                    ),
                    onPressed: () {
                      setState(() {
                        _isMultiSelect = !_isMultiSelect;
                        if (!_isMultiSelect) _selectedIds.clear();
                      });
                    },
                  ),
                ],
              ),
            ),

            if (_activeFolderName != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Row(
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: Text('Back to Folders (${_activeFolderName!})', style: const TextStyle(fontSize: 11)),
                      onPressed: () => setState(() => _activeFolderName = null),
                    ),
                    const Spacer(),
                    Text('${visible.length} item(s)', style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),

            if (_isMultiSelect)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Text(
                      '${_selectedIds.length} selected',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          if (_selectedIds.length == visible.length) {
                            _selectedIds.clear();
                          } else {
                            _selectedIds
                              ..clear()
                              ..addAll(visible.map((e) => e.id));
                          }
                        });
                      },
                      child: Text(
                        _selectedIds.length == visible.length && visible.isNotEmpty
                            ? 'None'
                            : 'Select All',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    if (_selectedIds.isNotEmpty) ...[
                      IconButton(
                        tooltip: 'Convert selected',
                        icon: const Icon(Icons.audiotrack_rounded, size: 19),
                        onPressed: () {
                          final sel = visible.where((a) => _selectedIds.contains(a.id)).toList();
                          widget.onConvertAssets?.call(sel);
                        },
                      ),
                      IconButton(
                        tooltip: 'Share selected',
                        icon: const Icon(Icons.share_rounded, size: 19),
                        onPressed: () => _shareAssets(
                          visible.where((a) => _selectedIds.contains(a.id)).toList(),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove selected',
                        icon: Icon(Icons.delete_outline_rounded, size: 19, color: theme.colorScheme.error),
                        onPressed: () => _confirmRemoveSelected(repo, visible),
                      ),
                    ],
                  ],
                ),
              ),

            Expanded(
              child: showFoldersList
                  ? _buildFoldersList(theme, folders, repo)
                  : (visible.isEmpty
                      ? _buildEmptyState(theme, repo)
                      : (_isGridView
                          ? _buildGridView(theme, visible, repo)
                          : _buildListView(theme, visible, repo))),
            ),
          ],
        );

        if (widget.embeddedInShell) return content;
        return Scaffold(
          appBar: AppBar(title: const Text('Media Library')),
          body: content,
        );
      },
    );
  }

  Widget _buildFoldersList(
    ThemeData theme,
    List<MediaFolderGroup> folders,
    MediaRepository repo,
  ) {
    if (folders.isEmpty) {
      return _buildEmptyState(theme, repo);
    }
    return RefreshIndicator(
      onRefresh: () => repo.syncDeviceAndOutputLibraries(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
        itemCount: folders.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (ctx, i) {
          final f = folders[i];
          final icon = switch (f.name.toLowerCase()) {
            'camera' => Icons.camera_alt_outlined,
            'downloads' || 'download' => Icons.download_rounded,
            'screen recordings' || 'movies' => Icons.screen_share_outlined,
            _ => Icons.folder_rounded,
          };
          return Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Icon(icon, color: theme.colorScheme.onPrimaryContainer),
              ),
              title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: Text(
                '${f.videoCount} video(s) • ${f.audioCount} audio file(s)',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() => _activeFolderName = f.name),
            ),
          );
        },
      ),
    );
  }

  Widget _buildListView(
    ThemeData theme,
    List<MediaAsset> items,
    MediaRepository repo,
  ) {
    return RefreshIndicator(
      onRefresh: () => repo.syncDeviceAndOutputLibraries(),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final asset = items[i];
          _ensureThumbLazy(asset, repo);
          final selected = _selectedIds.contains(asset.id);

          return Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
            child: ListTile(
              leading: _MediaThumb(asset: asset, selected: selected, isMultiSelect: _isMultiSelect),
              title: Text(
                asset.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              subtitle: Text(
                [
                  asset.formattedDuration,
                  asset.formattedSize,
                  if (asset.isVideo && asset.resolutionString.isNotEmpty) asset.resolutionString,
                  if (asset.audioCodec != null && asset.audioCodec!.isNotEmpty)
                    asset.audioCodec!.toUpperCase(),
                  if (asset.folderName.isNotEmpty) asset.folderName,
                ].join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: _isMultiSelect
                  ? Checkbox(
                      value: selected,
                      onChanged: (_) => _toggleItemSelection(asset),
                    )
                  : _buildAssetPopupMenu(asset, repo),
              onTap: _isMultiSelect
                  ? () => _toggleItemSelection(asset)
                  : () => _openAssetPrimary(asset, items),
              onLongPress: () {
                setState(() {
                  _isMultiSelect = true;
                  _selectedIds.add(asset.id);
                });
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildGridView(
    ThemeData theme,
    List<MediaAsset> items,
    MediaRepository repo,
  ) {
    return RefreshIndicator(
      onRefresh: () => repo.syncDeviceAndOutputLibraries(),
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.92,
        ),
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final asset = items[i];
          _ensureThumbLazy(asset, repo);
          final selected = _selectedIds.contains(asset.id);
          return Card(
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
                width: selected ? 2 : 1,
              ),
            ),
            child: InkWell(
              onTap: _isMultiSelect
                  ? () => _toggleItemSelection(asset)
                  : () => _openAssetPrimary(asset, items),
              onLongPress: () {
                setState(() {
                  _isMultiSelect = true;
                  _selectedIds.add(asset.id);
                });
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (asset.thumbnailPath != null && File(asset.thumbnailPath!).existsSync())
                          Image.file(File(asset.thumbnailPath!), fit: BoxFit.cover)
                        else
                          Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Icon(
                              asset.isVideo ? Icons.movie_rounded : Icons.music_note_rounded,
                              size: 38,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              asset.formattedDuration,
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        if (_isMultiSelect)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Icon(
                              selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                              color: selected ? theme.colorScheme.primary : Colors.white,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                asset.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${asset.formattedSize} • ${asset.isVideo && asset.resolutionString.isNotEmpty ? asset.resolutionString : (asset.audioCodec ?? 'AUDIO').toUpperCase()}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        _buildAssetPopupMenu(asset, repo),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildAssetPopupMenu(MediaAsset asset, MediaRepository repo) {
    return PopupMenuButton<String>(
      onSelected: (action) async {
        await repo.setActiveAsset(asset);
        if (!mounted) return;
        switch (action) {
          case 'play':
            await _openAssetPrimary(asset, [asset]);
            break;
          case 'convert':
            widget.onConvertAssets?.call([asset]);
            break;
          case 'edit':
            widget.onEditAudio?.call(asset);
            break;
          case 'tags':
            widget.onEditMetadata?.call(asset);
            break;
          case 'details':
            await _openAssetDetails(asset);
            break;
          case 'share':
            await _shareAssets([asset]);
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'play',
          child: Text(asset.isVideo ? 'Play Video' : 'Play Audio'),
        ),
        if (widget.onConvertAssets != null)
          const PopupMenuItem(value: 'convert', child: Text('Extract / Convert Audio')),
        if (widget.onEditAudio != null)
          const PopupMenuItem(value: 'edit', child: Text('Edit Audio Waveform')),
        if (widget.onEditMetadata != null)
          const PopupMenuItem(value: 'tags', child: Text('Edit Metadata Tags')),
        const PopupMenuItem(value: 'details', child: Text('Media Details & Tracks')),
        const PopupMenuItem(value: 'share', child: Text('Share File')),
      ],
    );
  }

  Widget _buildEmptyState(ThemeData theme, MediaRepository repo) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.perm_media_outlined, size: 52, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              _searchController.text.isNotEmpty
                  ? 'No matching media found'
                  : 'No media items indexed yet',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Import videos or audio files using the System Picker (SAF), or grant device media permissions above.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () => _importViaSaf(repo),
              icon: const Icon(Icons.file_open_outlined, size: 18),
              label: const Text('Import Media via SAF'),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleItemSelection(MediaAsset asset) {
    setState(() {
      if (_selectedIds.contains(asset.id)) {
        _selectedIds.remove(asset.id);
      } else {
        _selectedIds.add(asset.id);
      }
    });
  }
}

class _MediaThumb extends StatelessWidget {
  final MediaAsset asset;
  final bool selected;
  final bool isMultiSelect;

  const _MediaThumb({
    required this.asset,
    required this.selected,
    required this.isMultiSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasThumb =
        asset.thumbnailPath != null && File(asset.thumbnailPath!).existsSync();
    return Container(
      width: 52,
      height: 52,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: asset.isVideo
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasThumb)
            Image.file(File(asset.thumbnailPath!), fit: BoxFit.cover)
          else
            Icon(
              asset.isVideo ? Icons.movie_rounded : Icons.music_note_rounded,
              color: asset.isVideo
                  ? theme.colorScheme.onPrimaryContainer
                  : theme.colorScheme.onSecondaryContainer,
            ),
          if (isMultiSelect && selected)
            Container(
              color: theme.colorScheme.primary.withValues(alpha: 0.45),
              child: const Icon(Icons.check_rounded, color: Colors.white),
            ),
        ],
      ),
    );
  }
}
