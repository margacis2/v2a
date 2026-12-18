import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_info.dart';
import '../providers/app_state_provider.dart';
import '../services/github_update_service.dart';

/// Shared M3 card displaying About V2A metadata and full GitHub release updater controls.
class GitHubUpdateCard extends StatefulWidget {
  const GitHubUpdateCard({super.key});

  @override
  State<GitHubUpdateCard> createState() => _GitHubUpdateCardState();
}

class _GitHubUpdateCardState extends State<GitHubUpdateCard> {
  final GitHubUpdateService _updater = GitHubUpdateService();
  GitHubReleaseAsset? _selectedAsset;
  String? _actionStatus;

  @override
  void initState() {
    super.initState();
    _updater.addListener(_onUpdaterChanged);
    if (_updater.lastResult == null) {
      _updater.loadCachedResult();
    }
  }

  @override
  void dispose() {
    _updater.removeListener(_onUpdaterChanged);
    super.dispose();
  }

  void _onUpdaterChanged() {
    if (!mounted) return;
    setState(() {
      final result = _updater.lastResult;
      if (_selectedAsset == null && result?.recommendedAsset != null) {
        _selectedAsset = result!.recommendedAsset;
      }
    });
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Unknown date';
    final local = dt.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _downloadAndPrepareInstall(
    GitHubReleaseAsset asset,
    GitHubReleaseInfo? release,
  ) async {
    setState(() {
      _actionStatus = 'Downloading ${asset.name}...';
    });

    final dl = await _updater.downloadAndVerifyApk(asset: asset, release: release);
    if (!mounted) return;

    if (!dl.success || dl.filePath == null) {
      setState(() {
        _actionStatus = dl.errorMessage ?? 'APK download failed.';
      });
      return;
    }

    setState(() {
      _actionStatus = 'APK verified cleanly (${dl.verification?.packageName ?? AppInfo.androidApplicationId}). Launching Android installer...';
    });

    final installRes = await _updater.installDownloadedApk(dl.filePath!);
    if (!mounted) return;

    if (!installRes.launched) {
      setState(() {
        _actionStatus = installRes.errorMessage;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appState = context.watch<AppStateProvider?>();
    final result = _updater.lastResult;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(Icons.graphic_eq_rounded, color: theme.colorScheme.onPrimaryContainer),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'About V2A',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Version ${AppInfo.fullVersion} • ${AppInfo.edition}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'v${AppInfo.version}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _InfoRow(label: 'Developer', value: AppInfo.developerName),
            _InfoRow(label: 'Package ID', value: AppInfo.androidApplicationId),
            _InfoRow(label: 'Repository', value: 'margacis2/v2a'),
            const SizedBox(height: 12),

            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _updater.openOfficialUrl(AppInfo.githubProfileUrl),
                  icon: const Icon(Icons.person_outline, size: 16),
                  label: const Text('GitHub Profile'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _updater.openOfficialUrl(AppInfo.githubRepoUrl),
                  icon: const Icon(Icons.code_rounded, size: 16),
                  label: const Text('Official Repo'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _updater.openOfficialUrl(AppInfo.githubReleasesUrl),
                  icon: const Icon(Icons.history_rounded, size: 16),
                  label: const Text('Changelog'),
                ),
              ],
            ),
            const Divider(height: 24),

            if (appState != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatic GitHub update check', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Check official margacis2/v2a releases every 6 hours', style: TextStyle(fontSize: 12)),
                value: appState.autoCheckUpdates,
                onChanged: appState.setAutoCheckUpdates,
              ),

            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _updater.isChecking
                  ? null
                  : () => _updater.checkForUpdates(forceRefresh: true),
              icon: _updater.isChecking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_rounded, size: 18),
              label: Text(_updater.isChecking ? 'Checking GitHub...' : 'Check for Updates'),
            ),

            if (result != null) ...[
              const SizedBox(height: 14),
              _buildResultSection(theme, result),
            ],

            if (_updater.isDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: _updater.downloadTotalBytes > 0 ? _updater.downloadProgress : null,
              ),
              const SizedBox(height: 6),
              Text(
                _updater.downloadTotalBytes > 0
                    ? 'Downloading ${(100 * _updater.downloadProgress).toStringAsFixed(0)}% '
                        '(${(_updater.downloadedBytes / (1024 * 1024)).toStringAsFixed(1)} / '
                        '${(_updater.downloadTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB)'
                    : 'Downloading ${(_updater.downloadedBytes / (1024 * 1024)).toStringAsFixed(1)} MB...',
                style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
              ),
            ],

            if (_actionStatus != null) ...[
              const SizedBox(height: 10),
              Text(
                _actionStatus!,
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildResultSection(ThemeData theme, UpdateCheckResult result) {
    switch (result.state) {
      case UpdateCheckState.upToDate:
        final rel = result.release;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.green.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.green.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: Colors.green, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'V2A ${result.installedVersion.canonical} is up to date',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ],
              ),
              if (rel != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Latest GitHub tag: ${rel.tagName} (${_formatDate(rel.publishedAt)})',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              if (result.lastSuccessfulCheckAt != null)
                Text(
                  'Last checked: ${_formatDate(result.lastSuccessfulCheckAt)}'
                  '${result.fromCache ? ' (cached)' : ''}',
                  style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        );

      case UpdateCheckState.updateAvailable:
        final release = result.release!;
        final apks = release.apkAssets;
        final chosen = _selectedAsset ?? result.recommendedAsset ?? (apks.isNotEmpty ? apks.first : null);
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.new_releases_rounded, color: theme.colorScheme.primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Update Available: ${release.name} (${release.tagName})',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Installed: v${result.installedVersion.canonical}  ->  Latest: v${release.version?.canonical ?? release.tagName}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              Text(
                'Published: ${_formatDate(release.publishedAt)}'
                '${release.isPrerelease ? ' • Prerelease' : ''}',
                style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
              ),
              if (release.body.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  constraints: const BoxConstraints(maxHeight: 140),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      release.body.trim(),
                      style: const TextStyle(fontSize: 12, height: 1.4),
                    ),
                  ),
                ),
              ],
              if (apks.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Available APK Assets (${apks.length})',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: apks.map((asset) {
                    final isRecommended = asset == result.recommendedAsset;
                    final isSelected = chosen == asset;
                    return ChoiceChip(
                      label: Text(
                        '${asset.detectedAbi ?? asset.name} (${asset.formattedSize})'
                        '${isRecommended ? ' ★' : ''}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: isSelected,
                      onSelected: (_) => setState(() => _selectedAsset = asset),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (chosen != null && Theme.of(context).platform == TargetPlatform.android)
                    FilledButton.icon(
                      onPressed: _updater.isDownloading
                          ? null
                          : () => _downloadAndPrepareInstall(chosen, release),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Download & Verify APK'),
                    ),
                  if (_updater.downloadedApkPath != null &&
                      Theme.of(context).platform == TargetPlatform.android)
                    FilledButton.tonalIcon(
                      onPressed: () => _updater.installDownloadedApk(_updater.downloadedApkPath!),
                      icon: const Icon(Icons.install_mobile_rounded, size: 18),
                      label: const Text('Install Downloaded APK'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _updater.openOfficialUrl(release.htmlUrl),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('GitHub Release Page'),
                  ),
                ],
              ),
            ],
          ),
        );

      case UpdateCheckState.offline:
      case UpdateCheckState.rateLimited:
      case UpdateCheckState.apiUnavailable:
        final isOffline = result.state == UpdateCheckState.offline;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: (isOffline ? Colors.orange : theme.colorScheme.error).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: (isOffline ? Colors.orange : theme.colorScheme.error).withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isOffline ? Icons.wifi_off_rounded : Icons.cloud_off_rounded,
                    color: isOffline ? Colors.orange : theme.colorScheme.error,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isOffline
                          ? 'Network unavailable'
                          : result.state == UpdateCheckState.rateLimited
                              ? 'GitHub API rate limit reached'
                              : 'GitHub API unavailable',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ],
              ),
              if (result.errorMessage != null) ...[
                const SizedBox(height: 6),
                Text(result.errorMessage!, style: const TextStyle(fontSize: 12)),
              ],
              if (result.lastSuccessfulCheckAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Last successful check: ${_formatDate(result.lastSuccessfulCheckAt)}',
                  style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _updater.isChecking
                        ? null
                        : () => _updater.checkForUpdates(forceRefresh: true),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
                  TextButton.icon(
                    onPressed: () => _updater.openOfficialUrl(AppInfo.githubReleasesUrl),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open GitHub'),
                  ),
                ],
              ),
            ],
          ),
        );

      case UpdateCheckState.idle:
      case UpdateCheckState.checking:
        return const SizedBox.shrink();
    }
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
