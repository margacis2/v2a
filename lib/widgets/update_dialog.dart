import 'package:flutter/material.dart';
import '../services/update_service.dart';

class UpdateDialog extends StatefulWidget {
  final UpdateCheckResult result;

  const UpdateDialog({super.key, required this.result});

  static Future<void> show(BuildContext context, UpdateCheckResult result) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => UpdateDialog(result: result),
    );
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _isDownloading = false;
  double _progress = 0.0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedPath;
  String? _error;

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const mb = 1024 * 1024;
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  Future<void> _startDownload() async {
    final apk = widget.result.compatibleApk;
    if (apk == null) return;

    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _error = null;
    });

    try {
      final path = await UpdateService.downloadApk(
        apk,
        onProgress: (p, r, t) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _receivedBytes = r;
            _totalBytes = t;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadedPath = path;
      });
      await UpdateService.installApk(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _error = 'Download failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text('Update Available: v${r.latestVersion ?? ''}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Installed: v${r.currentVersion}  →  Latest: v${r.latestVersion ?? ''}',
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (r.releaseNotes != null && r.releaseNotes!.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Release Notes', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              Container(
                constraints: const BoxConstraints(maxHeight: 180),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    r.releaseNotes!.trim(),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            ],
            if (r.compatibleApk != null) ...[
              const SizedBox(height: 12),
              Text(
                'Package: ${r.compatibleApk!.name} (${_formatBytes(r.compatibleApk!.sizeBytes)})',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_isDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 6),
              Text(
                _totalBytes > 0
                    ? 'Downloading… ${(_progress * 100).toStringAsFixed(0)}% (${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)})'
                    : 'Downloading…',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_downloadedPath != null) ...[
              const SizedBox(height: 12),
              Text(
                'Download complete. Tap Install to continue.',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.green),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        if (r.releaseUrl != null)
          TextButton(
            onPressed: () => UpdateService.openUrl(r.releaseUrl!),
            child: const Text('Open GitHub'),
          ),
        if (_downloadedPath != null)
          FilledButton(
            onPressed: () => UpdateService.installApk(_downloadedPath!),
            child: const Text('Install'),
          )
        else if (r.compatibleApk != null && !_isDownloading)
          FilledButton(
            onPressed: _startDownload,
            child: const Text('Download & Install'),
          ),
      ],
    );
  }
}
