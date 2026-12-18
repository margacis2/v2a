import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Authentic waveform visualizer driven by decoded PCM peaks or real playback level.
/// Never invents random peaks when audio data is absent.
class AudioVisualizerWidget extends StatelessWidget {
  final bool isPlaying;
  final List<double> peaks;
  final double progress;
  final Color? color;
  final int barCount;
  final bool isLoading;
  final double height;

  const AudioVisualizerWidget({
    super.key,
    required this.isPlaying,
    this.peaks = const [],
    this.progress = 0.0,
    this.color,
    this.barCount = 36,
    this.isLoading = false,
    this.height = 76.0,
  });

  List<double> _resamplePeaks() {
    if (peaks.isEmpty) {
      return List<double>.filled(barCount, 0.08);
    }
    if (peaks.length == barCount) return peaks;

    final out = <double>[];
    final step = peaks.length / barCount;
    for (var i = 0; i < barCount; i++) {
      final start = (i * step).floor().clamp(0, peaks.length - 1);
      final end = ((i + 1) * step).ceil().clamp(start + 1, peaks.length);
      var maxVal = 0.0;
      for (var j = start; j < end; j++) {
        maxVal = math.max(maxVal, peaks[j]);
      }
      out.add(maxVal.clamp(0.05, 1.0));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final barColor = color ?? theme.colorScheme.primary;
    final resampled = _resamplePeaks();
    final clampedProgress = progress.clamp(0.0, 1.0);

    return SizedBox(
      height: height,
      child: isLoading
          ? Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2, color: barColor),
              ),
            )
          : CustomPaint(
              size: Size(double.infinity, height),
              painter: _RealWaveformBarsPainter(
                peaks: resampled,
                progress: clampedProgress,
                activeColor: barColor,
                inactiveColor: barColor.withValues(alpha: 0.25),
                isPlaying: isPlaying,
                hasAuthenticPeaks: peaks.isNotEmpty,
              ),
            ),
    );
  }
}

class _RealWaveformBarsPainter extends CustomPainter {
  final List<double> peaks;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final bool isPlaying;
  final bool hasAuthenticPeaks;

  const _RealWaveformBarsPainter({
    required this.peaks,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.isPlaying,
    required this.hasAuthenticPeaks,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;

    final count = peaks.length;
    final slotWidth = size.width / count;
    final barWidth = math.max(2.0, slotWidth * 0.58);
    final centerY = size.height / 2;
    final maxHalfH = (size.height / 2) - 4;

    final playedIndex = (progress * count).round();

    for (var i = 0; i < count; i++) {
      final amp = hasAuthenticPeaks ? peaks[i].clamp(0.06, 1.0) : 0.08;
      final barHeight = amp * maxHalfH * 2;
      final left = i * slotWidth + (slotWidth - barWidth) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, centerY - barHeight / 2, barWidth, barHeight),
        const Radius.circular(3),
      );

      final isPlayed = i <= playedIndex;
      final paint = Paint()
        ..color = isPlayed
            ? (isPlaying ? activeColor : activeColor.withValues(alpha: 0.78))
            : inactiveColor;
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RealWaveformBarsPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isPlaying != isPlaying ||
        oldDelegate.peaks != peaks ||
        oldDelegate.activeColor != activeColor;
  }
}
