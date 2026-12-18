import 'dart:io';
import 'package:flutter/material.dart';
import '../models/media_asset.dart';
import '../services/media_repository.dart';

class MediaDetailsScreen extends StatefulWidget {
  final MediaAsset asset;
  final VoidCallback? onConvert;
  final VoidCallback? onEditAudio;
  final VoidCallback? onEditMetadata;
  final VoidCallback? onPlay;

  const MediaDetailsScreen({
    super.key,
    required this.asset,
    this.onConvert,
    this.onEditAudio,
    this.onEditMetadata,
    this.onPlay,
  });

  @override
  State<MediaDetailsScreen> createState() => _MediaDetailsScreenState();
}

class _MediaDetailsScreenState extends State<MediaDetailsScreen> {
  late MediaAsset _asset;
  bool _isAnalyzing = false;

  @override
  void initState() {
    super.initState();
    _asset = widget.asset;
    if (_asset.needsReanalysis) {
      _runAnalysis(force: false);
    }
  }

  Future<void> _runAnalysis({required bool force}) async {
    setState(() => _isAnalyzing = true);
    final analyzed = await MediaRepository().analyzeAsset(_asset, force: force);
    if (!mounted) return;
    setState(() {
      _asset = analyzed;
      _isAnalyzing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tags = _asset.embeddedTags;
    final art = _asset.thumbnailPath ?? _asset.artworkPath;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Media Details'),
        actions: [
          IconButton(
            tooltip: 'Re-analyze with FFprobe',
            onPressed: _isAnalyzing ? null : () => _runAnalysis(force: true),
            icon: _isAnalyzing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 84,
                      height: 68,
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: art != null && File(art).existsSync()
                          ? Image.file(File(art), fit: BoxFit.cover)
                          : Icon(
                              _asset.isVideo
                                  ? Icons.movie_rounded
                                  : Icons.music_note_rounded,
                              size: 32,
                              color: theme.colorScheme.primary,
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _asset.displayName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _badge(theme, _asset.category.label.toUpperCase()),
                            _badge(
                              theme,
                              _asset.extension.replaceAll('.', '').toUpperCase(),
                            ),
                            _badge(
                              theme,
                              _asset.availabilityStatus.label,
                              color: _asset.isAvailable
                                  ? Colors.green
                                  : theme.colorScheme.error,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (widget.onPlay != null ||
              widget.onConvert != null ||
              widget.onEditAudio != null ||
              widget.onEditMetadata != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.onPlay != null)
                  FilledButton.icon(
                    onPressed: widget.onPlay,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(_asset.isVideo ? 'Play Video' : 'Play Audio'),
                  ),
                if (widget.onConvert != null)
                  FilledButton.tonalIcon(
                    onPressed: widget.onConvert,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('Convert Audio'),
                  ),
                if (widget.onEditAudio != null)
                  OutlinedButton.icon(
                    onPressed: widget.onEditAudio,
                    icon: const Icon(Icons.content_cut_rounded, size: 18),
                    label: const Text('Edit Waveform'),
                  ),
                if (widget.onEditMetadata != null)
                  OutlinedButton.icon(
                    onPressed: widget.onEditMetadata,
                    icon: const Icon(Icons.sell_outlined, size: 18),
                    label: const Text('Edit Tags'),
                  ),
              ],
            ),
          ],

          const SizedBox(height: 14),
          _sectionCard(theme, 'General & Container', [
            _row('Duration', _asset.formattedDuration),
            _row('File Size', _asset.formattedSize),
            _row(
              'Container',
              (_asset.containerFormat ?? _asset.extension.replaceAll('.', ''))
                  .toUpperCase(),
            ),
            _row('MIME Type', _asset.mimeType),
            _row('Source', _asset.sourceLocation.label),
            _row('Folder', _asset.folderName),
            _row('Modified', _fmtDate(_asset.modifiedAt)),
            _row('Imported', _fmtDate(_asset.importDate)),
          ]),

          if (_asset.isVideo) ...[
            const SizedBox(height: 10),
            _sectionCard(theme, 'Video Stream', [
              _row(
                'Resolution',
                _asset.resolutionString.isNotEmpty
                    ? _asset.resolutionString
                    : 'Probing...',
              ),
              _row(
                'Video Codec',
                _asset.videoCodec?.toUpperCase() ?? 'Probing...',
              ),
              _row(
                'Frame Rate',
                _asset.frameRate != null ? '${_asset.frameRate} fps' : 'Unavailable',
              ),
              _row(
                'Video Bitrate',
                _asset.videoBitrateKbps != null && _asset.videoBitrateKbps! > 0
                    ? '${_asset.videoBitrateKbps} kbps'
                    : 'Variable / Unavailable',
              ),
            ]),
          ],

          const SizedBox(height: 10),
          _sectionCard(
            theme,
            'Audio Tracks (${_asset.audioTracks.length})',
            _asset.audioTracks.isEmpty
                ? [
                    _row('Audio Codec', _asset.audioCodec?.toUpperCase() ?? 'None'),
                    if (_asset.sampleRateHz != null)
                      _row('Sample Rate', '${_asset.sampleRateHz} Hz'),
                    if (_asset.channelCount != null)
                      _row('Channels', '${_asset.channelCount} ch'),
                    if (_asset.channelLayout != null)
                      _row('Channel Layout', _asset.channelLayout!),
                    if (_asset.audioBitrateKbps != null && _asset.audioBitrateKbps! > 0)
                      _row('Bitrate', '${_asset.audioBitrateKbps} kbps'),
                  ]
                : _asset.audioTracks.map((t) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.displayName,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Stream 0:${t.index} (audio #${t.audioStreamIndex}) • ${t.sampleRate} Hz • ${t.channels}ch',
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
          ),

          if (_asset.isVideo || _asset.subtitleTracks.isNotEmpty) ...[
            const SizedBox(height: 10),
            _sectionCard(
              theme,
              'Embedded Subtitles (${_asset.subtitleTracks.length})',
              _asset.subtitleTracks.isEmpty
                  ? [
                      const Text(
                        'No embedded subtitle tracks detected. External SRT, VTT, or ASS subtitles can be attached inside the Video Player.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ]
                  : _asset.subtitleTracks
                      .map((s) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(
                              s.displayName,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ))
                      .toList(),
            ),
          ],

          const SizedBox(height: 10),
          _sectionCard(theme, 'Embedded Metadata', [
            _row('Title', tags.title ?? '—'),
            _row('Artist', tags.artist ?? '—'),
            _row('Album', tags.album ?? '—'),
            _row('Genre', tags.genre ?? '—'),
            _row('Year', tags.year ?? '—'),
            _row('Track #', tags.trackNumber ?? '—'),
          ]),

          const SizedBox(height: 10),
          _sectionCard(theme, 'Storage Reference', [
            const Text(
              'Content URI',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
            const SizedBox(height: 2),
            SelectableText(
              _asset.contentUri,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
            if (_asset.filePath != null && _asset.filePath != _asset.contentUri) ...[
              const SizedBox(height: 8),
              const Text(
                'Filesystem Path',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
              const SizedBox(height: 2),
              SelectableText(
                _asset.filePath!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ],
          ]),
        ],
      ),
    );
  }

  Widget _badge(ThemeData theme, String label, {Color? color}) {
    final c = color ?? theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: c),
      ),
    );
  }

  Widget _sectionCard(ThemeData theme, String title, List<Widget> children) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              v,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtDate(DateTime dt) {
    final l = dt.toLocal();
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')} '
        '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }
}
