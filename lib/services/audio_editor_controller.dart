import 'package:flutter/foundation.dart';

class AudioRegion {
  final String id;
  final String label;
  final int startMs;
  final int endMs;
  final double fadeInSec;
  final double fadeOutSec;

  const AudioRegion({
    required this.id,
    required this.label,
    required this.startMs,
    required this.endMs,
    this.fadeInSec = 0.0,
    this.fadeOutSec = 0.0,
  });

  int get durationMs => (endMs - startMs).clamp(0, endMs);

  AudioRegion copyWith({
    String? id,
    String? label,
    int? startMs,
    int? endMs,
    double? fadeInSec,
    double? fadeOutSec,
  }) {
    return AudioRegion(
      id: id ?? this.id,
      label: label ?? this.label,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      fadeInSec: fadeInSec ?? this.fadeInSec,
      fadeOutSec: fadeOutSec ?? this.fadeOutSec,
    );
  }
}

class _EditorSnapshot {
  final List<AudioRegion> regions;
  final int selectedIndex;

  const _EditorSnapshot(this.regions, this.selectedIndex);
}

class AudioEditorController extends ChangeNotifier {
  int _totalDurationMs = 0;
  int get totalDurationMs => _totalDurationMs;

  List<AudioRegion> _regions = [];
  List<AudioRegion> get regions => List.unmodifiable(_regions);

  int _selectedRegionIndex = 0;
  int get selectedRegionIndex => _selectedRegionIndex;

  AudioRegion? get activeRegion =>
      (_selectedRegionIndex >= 0 && _selectedRegionIndex < _regions.length)
          ? _regions[_selectedRegionIndex]
          : null;

  double _zoomFactor = 1.0;
  double get zoomFactor => _zoomFactor;

  double _scrollNormalized = 0.0;
  double get scrollNormalized => _scrollNormalized;

  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void initialize(int totalDurationMs) {
    _totalDurationMs = totalDurationMs > 0 ? totalDurationMs : 1000;
    _regions = [
      AudioRegion(
        id: 'region_1',
        label: 'Region 1',
        startMs: 0,
        endMs: _totalDurationMs,
      ),
    ];
    _selectedRegionIndex = 0;
    _zoomFactor = 1.0;
    _scrollNormalized = 0.0;
    _undoStack.clear();
    _redoStack.clear();
    notifyListeners();
  }

  void _pushUndoState() {
    _undoStack.add(
      _EditorSnapshot(
        _regions.map((r) => r.copyWith()).toList(),
        _selectedRegionIndex,
      ),
    );
    if (_undoStack.length > 50) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(
      _EditorSnapshot(
        _regions.map((r) => r.copyWith()).toList(),
        _selectedRegionIndex,
      ),
    );
    final prev = _undoStack.removeLast();
    _regions = prev.regions;
    _selectedRegionIndex =
        prev.selectedIndex.clamp(0, (_regions.length - 1).clamp(0, 999));
    notifyListeners();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(
      _EditorSnapshot(
        _regions.map((r) => r.copyWith()).toList(),
        _selectedRegionIndex,
      ),
    );
    final next = _redoStack.removeLast();
    _regions = next.regions;
    _selectedRegionIndex =
        next.selectedIndex.clamp(0, (_regions.length - 1).clamp(0, 999));
    notifyListeners();
  }

  void selectRegion(int index) {
    if (index >= 0 && index < _regions.length) {
      _selectedRegionIndex = index;
      notifyListeners();
    }
  }

  void updateActiveRegionBounds({
    int? startMs,
    int? endMs,
    bool recordUndo = true,
  }) {
    final current = activeRegion;
    if (current == null) return;

    final minSpan = 50;
    int nextStart = startMs ?? current.startMs;
    int nextEnd = endMs ?? current.endMs;
    nextStart = nextStart.clamp(0, (_totalDurationMs - minSpan).clamp(0, _totalDurationMs));
    nextEnd = nextEnd.clamp((nextStart + minSpan).clamp(0, _totalDurationMs), _totalDurationMs);

    if (nextStart == current.startMs && nextEnd == current.endMs) return;

    if (recordUndo) _pushUndoState();
    _regions[_selectedRegionIndex] = current.copyWith(
      startMs: nextStart,
      endMs: nextEnd,
    );
    notifyListeners();
  }

  void updateActiveFades({double? fadeInSec, double? fadeOutSec}) {
    final current = activeRegion;
    if (current == null) return;
    _pushUndoState();
    _regions[_selectedRegionIndex] = current.copyWith(
      fadeInSec: (fadeInSec ?? current.fadeInSec).clamp(0.0, 30.0),
      fadeOutSec: (fadeOutSec ?? current.fadeOutSec).clamp(0.0, 30.0),
    );
    notifyListeners();
  }

  void addRegion({int? startMs, int? endMs}) {
    _pushUndoState();
    final span = (_totalDurationMs * 0.25).round().clamp(500, _totalDurationMs);
    final lastEnd = _regions.isNotEmpty ? _regions.last.endMs : 0;
    final defaultStart =
        startMs ?? (lastEnd < _totalDurationMs - 500 ? lastEnd : 0);
    final defaultEnd =
        endMs ?? (defaultStart + span).clamp(defaultStart + 100, _totalDurationMs);

    final nextNum = _regions.length + 1;
    _regions.add(
      AudioRegion(
        id: 'region_${DateTime.now().microsecondsSinceEpoch}',
        label: 'Region $nextNum',
        startMs: defaultStart,
        endMs: defaultEnd,
      ),
    );
    _selectedRegionIndex = _regions.length - 1;
    notifyListeners();
  }

  void deleteActiveRegion() {
    if (_regions.length <= 1) return;
    _pushUndoState();
    _regions.removeAt(_selectedRegionIndex);
    _selectedRegionIndex =
        _selectedRegionIndex.clamp(0, _regions.length - 1);
    notifyListeners();
  }

  /// Splits the active region at [splitMs] into two consecutive regions.
  bool splitActiveRegionAt(int splitMs) {
    final current = activeRegion;
    if (current == null) return false;
    if (splitMs <= current.startMs + 100 || splitMs >= current.endMs - 100) {
      return false;
    }

    _pushUndoState();
    final first = current.copyWith(
      endMs: splitMs,
      fadeOutSec: 0.0,
    );
    final second = AudioRegion(
      id: 'region_${DateTime.now().microsecondsSinceEpoch}',
      label: '${current.label} (Part 2)',
      startMs: splitMs,
      endMs: current.endMs,
      fadeInSec: 0.0,
      fadeOutSec: current.fadeOutSec,
    );
    _regions[_selectedRegionIndex] = first;
    _regions.insert(_selectedRegionIndex + 1, second);
    notifyListeners();
    return true;
  }

  void setZoom(double zoom) {
    _zoomFactor = zoom.clamp(1.0, 20.0);
    if (_zoomFactor <= 1.0) {
      _scrollNormalized = 0.0;
    }
    notifyListeners();
  }

  void setScrollNormalized(double scroll) {
    _scrollNormalized = scroll.clamp(0.0, 1.0);
    notifyListeners();
  }

  static String formatMs(int ms) {
    final safe = ms.clamp(0, 864000000);
    final d = Duration(milliseconds: safe);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    final millis = d.inMilliseconds.remainder(1000);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${millis.toString().padLeft(3, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${millis.toString().padLeft(3, '0')}';
  }

  static int? parseTimestampMs(String input) {
    final clean = input.trim();
    if (clean.isEmpty) return null;

    final plain = double.tryParse(clean);
    if (plain != null) return (plain * 1000).round();

    final parts = clean.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final secParts = parts[2].split('.');
      final s = int.tryParse(secParts[0]);
      if (h == null || m == null || s == null) return null;
      final ms = secParts.length > 1
          ? (int.tryParse(secParts[1].padRight(3, '0').substring(0, 3)) ?? 0)
          : 0;
      return (h * 3600000) + (m * 60000) + (s * 1000) + ms;
    } else if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final secParts = parts[1].split('.');
      final s = int.tryParse(secParts[0]);
      if (m == null || s == null) return null;
      final ms = secParts.length > 1
          ? (int.tryParse(secParts[1].padRight(3, '0').substring(0, 3)) ?? 0)
          : 0;
      return (m * 60000) + (s * 1000) + ms;
    }
    return null;
  }
}
