import 'package:flutter/material.dart';
import '../models/media_asset.dart';
import '../services/media_repository.dart';
import '../services/media_storage_bridge.dart';

/// Displays Android-version-aware permission rationale, partial visual access actions
/// (Android 14+), denied/permanently-denied recovery, and SAF document import fallback.
class PermissionGateCard extends StatelessWidget {
  final MediaPermissionStatus status;
  final bool compact;
  final VoidCallback onGrantPressed;
  final VoidCallback onOpenSettings;
  final VoidCallback onImportSaf;

  const PermissionGateCard({
    super.key,
    required this.status,
    this.compact = false,
    required this.onGrantPressed,
    required this.onOpenSettings,
    required this.onImportSaf,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (status.isFullAccess) return const SizedBox.shrink();

    final isPartial = status.isPartialAccess || status.state == MediaPermissionState.partial;
    final isPermDenied = status.state == MediaPermissionState.permanentlyDenied;

    final title = isPartial
        ? 'Partial Media Access Active'
        : (isPermDenied ? 'Media Permission Denied' : 'Allow Media Library Access');

    final description = isPartial
        ? 'You granted access to selected videos/photos. Grant full video & audio access or select additional files anytime.'
        : (isPermDenied
            ? 'Media permission is disabled in Android settings. Open Settings to allow Videos & Audio, or import files directly via System Picker (SAF).'
            : 'V2A needs permission to browse your device Videos and Audio files locally inside the app. Nothing leaves your device.');

    return Card(
      elevation: 0,
      color: (isPartial ? Colors.amber : theme.colorScheme.primary)
          .withValues(alpha: 0.09),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: (isPartial ? Colors.amber : theme.colorScheme.primary)
              .withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isPartial
                      ? Icons.perm_media_outlined
                      : (isPermDenied ? Icons.lock_outline_rounded : Icons.folder_shared_rounded),
                  color: isPartial ? Colors.amber.shade800 : theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              description,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isPermDenied)
                  FilledButton.icon(
                    onPressed: onGrantPressed,
                    icon: const Icon(Icons.verified_user_outlined, size: 17),
                    label: Text(isPartial ? 'Allow All / More Media' : 'Grant Media Access'),
                  ),
                if (isPermDenied)
                  FilledButton.icon(
                    onPressed: onOpenSettings,
                    icon: const Icon(Icons.settings_outlined, size: 17),
                    label: const Text('Open Android Settings'),
                  ),
                OutlinedButton.icon(
                  onPressed: onImportSaf,
                  icon: const Icon(Icons.file_open_outlined, size: 17),
                  label: const Text('Import via System Picker'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared bar allowing Convert, Editor, and Metadata workspaces to pick any
/// already-imported MediaAsset from the centralized MediaRepository without re-importing.
class SharedAssetPickerStrip extends StatelessWidget {
  final MediaRepository repo;
  final bool videosOnly;
  final bool audiosOnly;
  final String? selectedAssetId;
  final ValueChanged<MediaAsset> onSelectAsset;
  final VoidCallback? onImportNewSaf;

  const SharedAssetPickerStrip({
    super.key,
    required this.repo,
    this.videosOnly = false,
    this.audiosOnly = false,
    this.selectedAssetId,
    required this.onSelectAsset,
    this.onImportNewSaf,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var items = repo.allAssets.where((a) {
      if (videosOnly) return a.isVideo;
      if (audiosOnly) return a.isAudio;
      return a.hasAudioTracks || a.isAudio || a.isVideo;
    }).toList();

    // Prioritize selected assets + active asset at the front
    final selIds = repo.selectedAssetIds;
    items.sort((a, b) {
      final aActive = a.id == repo.activeAssetId ? 2 : (selIds.contains(a.id) ? 1 : 0);
      final bActive = b.id == repo.activeAssetId ? 2 : (selIds.contains(b.id) ? 1 : 0);
      if (aActive != bActive) return bActive.compareTo(aActive);
      return b.importDate.compareTo(a.importDate);
    });
    if (items.length > 20) items = items.take(20).toList();

    if (items.isEmpty && onImportNewSaf == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.hub_outlined, size: 15, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                items.isEmpty
                    ? 'No shared library media imported yet'
                    : 'Shared Media Library (${items.length} ready)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (onImportNewSaf != null)
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: onImportNewSaf,
                icon: const Icon(Icons.file_open_outlined, size: 15),
                label: const Text('Import (SAF)', style: TextStyle(fontSize: 11)),
              ),
          ],
        ),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 6),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final asset = items[i];
                final isSelected = selectedAssetId == asset.id ||
                    (selectedAssetId == null && asset.id == repo.activeAssetId);
                return ChoiceChip(
                  avatar: Icon(
                    asset.isVideo ? Icons.movie_outlined : Icons.music_note_rounded,
                    size: 16,
                  ),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      asset.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  selected: isSelected,
                  onSelected: (_) => onSelectAsset(asset),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
