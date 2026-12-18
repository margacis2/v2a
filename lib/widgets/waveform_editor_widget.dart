import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/audio_editor_controller.dart';
import '../services/waveform_service.dart';

/// Interactive, zoomable, multi-region waveform editor driven by authentic audio peaks.
class WaveformEditorWidget extends StatefulWidget {
  final AudioEditorController controller;
  final WaveformExtractionResult? waveform;
  final bool isLoadingWaveform;
  final int playheadMs;
  final ValueChanged<int>? onSeekMs;
  final VoidCallback? onRetryWaveform;

  const WaveformEditorWidget({
    super.key,
    required this.controller,
    required this.waveform,
    required this.isLoadingWaveform,
    this.playheadMs = 0,
    this.onSeekMs,
    this.onRetryWaveform,
  });

  @override
  State<WaveformEditorWidget> createState() => _WaveformEditorWidgetState();
}

class _WaveformEditorWidgetState extends State<WaveformEditorWidget> {
  String? _draggingEdge; // 'start' | 'end' | null

  int _dxToMs(double dx, double width) {
    final total = widget.controller.totalDurationMs;
    if (total <= 0 || width <= 0) return 0;

    final zoom = widget.controller.zoomFactor;
    final viewSpanRatio = 1.0 / zoom;
    final maxScroll = (1.0 - viewSpanRatio).clamp(0.0, 1.0);
    final viewStartRatio = widget.controller.scrollNormalized * maxScroll;

    final ratioInView = (dx / width).clamp(0.0, 1.0);
    final globalRatio = (viewStartRatio + ratioInView * viewSpanRatio).clamp(0.0, 1.0);
    return (globalRatio * total).round().clamp(0, total);
  }

  void _handlePanStart(DragStartDetails details, double width) {
    final active = widget.controller.activeRegion;
    if (active == null || widget.controller.totalDurationMs <= 0) return;

    final tappedMs = _dxToMs(details.localPosition.dx, width);
    final distToStart = (tappedMs - active.startMs).abs();
    final distToEnd = (tappedMs - active.endMs).abs();

    final handleToleranceMs =
        ((widget.controller.totalDurationMs / widget.controller.zoomFactor) * 0.06).round();

    if (distToStart <= distToEnd && distToStart <= math.max(500, handleToleranceMs)) {
      _draggingEdge = 'start';
    } else if (distToEnd <= math.max(500, handleToleranceMs)) {
      _draggingEdge = 'end';
    } else {
      _draggingEdge = null;
      widget.onSeekMs?.call(tappedMs);
    }
  }

  void _handlePanUpdate(DragUpdateDetails details, double width) {
    final active = widget.controller.activeRegion;
    if (active == null) return;
    final ms = _dxToMs(details.localPosition.dx, width);

    if (_draggingEdge == 'start') {
      widget.controller.updateActiveRegionBounds(startMs: ms, recordUndo: false);
    } else if (_draggingEdge == 'end') {
      widget.controller.updateActiveRegionBounds(endMs: ms, recordUndo: false);
    } else {
      widget.onSeekMs?.call(ms);
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    if (_draggingEdge != null) {
      final active = widget.controller.activeRegion;
      if (active != null) {
        widget.controller.updateActiveRegionBounds(
          startMs: active.startMs,
          endMs: active.endMs,
          recordUndo: true,
        );
      }
      _draggingEdge = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peaks = widget.waveform?.peaks ?? const <double>[];
    final hasAuthentic = widget.waveform?.isAuthentic ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 170,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: widget.isLoadingWaveform
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      SizedBox(height: 10),
                      Text('Decoding audio waveform...', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                )
              : !hasAuthentic || peaks.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 32,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              widget.waveform?.errorMessage ??
                                  'Waveform unavailable for this media source',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (widget.onRetryWaveform != null) ...[
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: widget.onRetryWaveform,
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('Retry Decode'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        return GestureDetector(
                          onTapDown: (d) {
                            final ms = _dxToMs(d.localPosition.dx, constraints.maxWidth);
                            widget.onSeekMs?.call(ms);
                          },
                          onHorizontalDragStart: (d) => _handlePanStart(d, constraints.maxWidth),
                          onHorizontalDragUpdate: (d) => _handlePanUpdate(d, constraints.maxWidth),
                          onHorizontalDragEnd: _handlePanEnd,
                          child: CustomPaint(
                            size: Size(constraints.maxWidth, 170),
                            painter: _InteractiveWaveformPainter(
                              peaks: peaks,
                              totalDurationMs: widget.controller.totalDurationMs,
                              regions: widget.controller.regions,
                              selectedRegionIndex: widget.controller.selectedRegionIndex,
                              zoomFactor: widget.controller.zoomFactor,
                              scrollNormalized: widget.controller.scrollNormalized,
                              playheadMs: widget.playheadMs,
                              primaryColor: theme.colorScheme.primary,
                              secondaryColor: theme.colorScheme.secondary,
                              surfaceVariantColor: theme.colorScheme.onSurfaceVariant,
                              errorColor: theme.colorScheme.error,
                            ),
                          ),
                        );
                      },
                    ),
        ),
        if (widget.controller.zoomFactor > 1.01) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.swap_horiz, size: 16),
              const SizedBox(width: 6),
              const Text('Pan', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  value: widget.controller.scrollNormalized.clamp(0.0, 1.0),
                  onChanged: widget.controller.setScrollNormalized,
                ),
              ),
              Text(
                '${widget.controller.zoomFactor.toStringAsFixed(1)}x',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _InteractiveWaveformPainter extends CustomPainter {
  final List<double> peaks;
  final int totalDurationMs;
  final List<AudioRegion> regions;
  final int selectedRegionIndex;
  final double zoomFactor;
  final double scrollNormalized;
  final int playheadMs;
  final Color primaryColor;
  final Color secondaryColor;
  final Color surfaceVariantColor;
  final Color errorColor;

  const _InteractiveWaveformPainter({
    required this.peaks,
    required this.totalDurationMs,
    required this.regions,
    required this.selectedRegionIndex,
    required this.zoomFactor,
    required this.scrollNormalized,
    required this.playheadMs,
    required this.primaryColor,
    required this.secondaryColor,
    required this.surfaceVariantColor,
    required this.errorColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty || totalDurationMs <= 0) return;

    final viewSpanRatio = 1.0 / zoomFactor;
    final maxScroll = (1.0 - viewSpanRatio).clamp(0.0, 1.0);
    final viewStartRatio = scrollNormalized * maxScroll;
    final viewEndRatio = (viewStartRatio + viewSpanRatio).clamp(0.0, 1.0);

    double msToX(int ms) {
      final ratio = ms / totalDurationMs;
      return ((ratio - viewStartRatio) / viewSpanRatio) * size.width;
    }

    // 1. Draw unselected vs selected regions backdrop
    for (var i = 0; i < regions.length; i++) {
      final r = regions[i];
      final x1 = msToX(r.startMs).clamp(0.0, size.width);
      final x2 = msToX(r.endMs).clamp(0.0, size.width);
      if (x2 <= x1) continue;

      final isActive = i == selectedRegionIndex;
      final bgPaint = Paint()
        ..color = (isActive ? primaryColor : secondaryColor)
            .withValues(alpha: isActive ? 0.16 : 0.08);
      canvas.drawRect(Rect.fromLTRB(x1, 0, x2, size.height), bgPaint);

      // Draw Fade-In / Fade-Out envelope curves for active region
      if (isActive && (r.fadeInSec > 0 || r.fadeOutSec > 0)) {
        final fadePaint = Paint()
          ..color = secondaryColor.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;

        if (r.fadeInSec > 0) {
          final fadeInEndX = msToX(r.startMs + (r.fadeInSec * 1000).round())
              .clamp(x1, x2);
          final path = Path()
            ..moveTo(x1, size.height - 6)
            ..lineTo(fadeInEndX, 12);
          canvas.drawPath(path, fadePaint);
        }
        if (r.fadeOutSec > 0) {
          final fadeOutStartX = msToX(r.endMs - (r.fadeOutSec * 1000).round())
              .clamp(x1, x2);
          final path = Path()
            ..moveTo(fadeOutStartX, 12)
            ..lineTo(x2, size.height - 6);
          canvas.drawPath(path, fadePaint);
        }
      }
    }

    // 2. Draw waveform bars sliced to current zoom viewport
    final startIdx = (viewStartRatio * peaks.length).floor().clamp(0, peaks.length - 1);
    final endIdx = (viewEndRatio * peaks.length).ceil().clamp(startIdx + 1, peaks.length);
    final visibleCount = endIdx - startIdx;
    final barSlot = size.width / visibleCount;
    final barW = math.max(1.5, barSlot * 0.65);
    final midY = size.height / 2;
    final maxAmpH = midY - 14;

    for (var i = 0; i < visibleCount; i++) {
      final peakIndex = startIdx + i;
      final amp = peaks[peakIndex].clamp(0.03, 1.0);
      final ms = ((peakIndex / peaks.length) * totalDurationMs).round();

      var inActiveRegion = false;
      var inAnyRegion = false;
      for (var rIdx = 0; rIdx < regions.length; rIdx++) {
        final r = regions[rIdx];
        if (ms >= r.startMs && ms <= r.endMs) {
          inAnyRegion = true;
          if (rIdx == selectedRegionIndex) inActiveRegion = true;
        }
      }

      final paint = Paint()
        ..color = inActiveRegion
            ? primaryColor
            : inAnyRegion
                ? secondaryColor.withValues(alpha: 0.75)
                : surfaceVariantColor.withValues(alpha: 0.35);

      final barH = math.max(4.0, amp * maxAmpH * 2);
      final x = i * barSlot + (barSlot - barW) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, midY - barH / 2, barW, barH),
          const Radius.circular(2),
        ),
        paint,
      );
    }

    // 3. Draw draggable trim handles for the active region
    if (selectedRegionIndex >= 0 && selectedRegionIndex < regions.length) {
      final active = regions[selectedRegionIndex];
      final startX = msToX(active.startMs);
      final endX = msToX(active.endMs);

      final handleLinePaint = Paint()
        ..color = primaryColor
        ..strokeWidth = 2.5;
      final handleCapPaint = Paint()..color = primaryColor;

      if (startX >= -4 && startX <= size.width + 4) {
        final sx = startX.clamp(0.0, size.width);
        canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), handleLinePaint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH((sx - 5).clamp(0.0, size.width - 10), 4, 10, 22),
            const Radius.circular(4),
          ),
          handleCapPaint,
        );
      }

      if (endX >= -4 && endX <= size.width + 4) {
        final ex = endX.clamp(0.0, size.width);
        canvas.drawLine(Offset(ex, 0), Offset(ex, size.height), handleLinePaint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH((ex - 5).clamp(0.0, size.width - 10), size.height - 26, 10, 22),
            const Radius.circular(4),
          ),
          handleCapPaint,
        );
      }
    }

    // 4. Draw live playhead cursor
    if (playheadMs > 0) {
      final px = msToX(playheadMs);
      if (px >= 0 && px <= size.width) {
        final playPaint = Paint()
          ..color = errorColor
          ..strokeWidth = 2.0;
        canvas.drawLine(Offset(px, 0), Offset(px, size.height), playPaint);
        canvas.drawCircle(Offset(px, 8), 4.5, Paint()..color = errorColor);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _InteractiveWaveformPainter oldDelegate) => true;
}
