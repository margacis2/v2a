import 'package:flutter/material.dart';

import '../models/conversion_config.dart';
import '../models/media_asset.dart';
import '../services/audio_recorder_service.dart';
import '../services/media_repository.dart';

class VoiceRecorderSheet extends StatefulWidget {
  final ValueChanged<MediaAsset>? onRecorded;

  const VoiceRecorderSheet({super.key, this.onRecorded});

  static Future<MediaAsset?> show(BuildContext context) {
    return showModalBottomSheet<MediaAsset>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const VoiceRecorderSheet(),
    );
  }

  @override
  State<VoiceRecorderSheet> createState() => _VoiceRecorderSheetState();
}

class _VoiceRecorderSheetState extends State<VoiceRecorderSheet> {
  final AudioRecorderService _recorder = AudioRecorderService();
  MicrophoneInfo? _micInfo;
  AudioFormat _format = AudioFormat.m4a;
  bool _highQuality = true;
  bool _noiseSuppression = true;
  bool _stereo = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _recorder.addListener(_onChanged);
    _loadMicInfo();
  }

  @override
  void dispose() {
    _recorder.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMicInfo() async {
    final info = await _recorder.getMicInfo();
    if (mounted) setState(() => _micInfo = info);
  }

  String _fmtDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      await _recorder.startRecording(
        format: _format,
        sampleRate: _highQuality ? 48000 : 44100,
        bitrateBps: _highQuality ? 256000 : 128000,
        stereo: _stereo,
        noiseSuppression: _noiseSuppression,
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _stop() async {
    setState(() => _error = null);
    try {
      final asset = await _recorder.stopAndSave();
      if (asset != null) {
        await MediaRepository().setActiveAsset(asset);
        widget.onRecorded?.call(asset);
        if (mounted) Navigator.of(context).pop(asset);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _recorder.status;
    final isIdle = status == RecorderStatus.idle;
    final isRecording = status == RecorderStatus.recording;
    final isPaused = status == RecorderStatus.paused;
    final isBusy = status == RecorderStatus.finalizing;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.mic_rounded, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Voice & Audio Recorder',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: isIdle ? () => Navigator.of(context).pop() : null,
              ),
            ],
          ),
          if (_micInfo != null && _micInfo!.inputs.isNotEmpty)
            Text(
              'Input: ${_micInfo!.inputs.first}',
              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
            ),
          const SizedBox(height: 16),
          Center(
            child: Text(
              _fmtDuration(_recorder.elapsed),
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w900,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isRecording
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: isRecording ? _recorder.level.clamp(0.03, 1.0) : 0.0,
              minHeight: 8,
            ),
          ),
          const SizedBox(height: 14),
          if (isIdle) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Format:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ChoiceChip(
                  label: const Text('M4A'),
                  selected: _format == AudioFormat.m4a,
                  onSelected: (_) => setState(() => _format = AudioFormat.m4a),
                ),
                ChoiceChip(
                  label: const Text('MP3'),
                  selected: _format == AudioFormat.mp3,
                  onSelected: (_) => setState(() => _format = AudioFormat.mp3),
                ),
                ChoiceChip(
                  label: const Text('WAV'),
                  selected: _format == AudioFormat.wav,
                  onSelected: (_) => setState(() => _format = AudioFormat.wav),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('High-Quality Capture (48 kHz / 256 kbps)'),
              value: _highQuality,
              onChanged: (v) => setState(() => _highQuality = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Hardware Speech Noise Suppression'),
              value: _noiseSuppression,
              onChanged: (v) => setState(() => _noiseSuppression = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Stereo Channels'),
              value: _stereo,
              onChanged: (v) => setState(() => _stereo = v),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          if (!_recorder.isSupported)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Native microphone recording is available on Android devices.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
            )
          else if (isBusy)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(),
              ),
            )
          else if (isIdle)
            FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.fiber_manual_record_rounded),
              label: const Text('Start Recording'),
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: isPaused ? _recorder.resume : _recorder.pause,
                    icon: Icon(isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                    label: Text(isPaused ? 'Resume' : 'Pause'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.colorScheme.error,
                      foregroundColor: theme.colorScheme.onError,
                    ),
                    onPressed: _stop,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Stop & Save'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
