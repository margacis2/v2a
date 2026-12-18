import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Parses and shifts SRT and WebVTT cue timestamps by [offsetMs] so ExoPlayer
/// renders synchronized subtitles cleanly with user-configured delay/advance.
class SubtitleSyncHelper {
  SubtitleSyncHelper._();

  static final RegExp _srtTimingLine = RegExp(
    r'^(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})\s*-->\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3})(.*)$',
  );
  static final RegExp _vttShortTimingLine = RegExp(
    r'^(\d{2}:\d{2}\.\d{3})\s*-->\s*(\d{2}:\d{2}\.\d{3})(.*)$',
  );

  static String shiftSubtitleContent(
    String rawContent, {
    required int offsetMs,
    bool isVtt = false,
  }) {
    if (offsetMs == 0) return rawContent;
    final lines = rawContent.split(RegExp(r'\r?\n'));
    final out = StringBuffer();

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final fullMatch = _srtTimingLine.firstMatch(line);
      if (fullMatch != null) {
        final startMs = (_parseTimestampMs(fullMatch.group(1)!) + offsetMs).clamp(0, 86400000);
        final endMs = (_parseTimestampMs(fullMatch.group(2)!) + offsetMs)
            .clamp(startMs + 50, 86400000);
        final tail = fullMatch.group(3) ?? '';
        final sep = isVtt ? '.' : ',';
        out.writeln('${_formatMs(startMs, msSep: sep)} --> ${_formatMs(endMs, msSep: sep)}$tail');
        continue;
      }

      final shortMatch = _vttShortTimingLine.firstMatch(line);
      if (shortMatch != null) {
        final startMs =
            (_parseTimestampMs('00:${shortMatch.group(1)!}') + offsetMs).clamp(0, 86400000);
        final endMs = (_parseTimestampMs('00:${shortMatch.group(2)!}') + offsetMs)
            .clamp(startMs + 50, 86400000);
        final tail = shortMatch.group(3) ?? '';
        out.writeln('${_formatMs(startMs, msSep: '.')} --> ${_formatMs(endMs, msSep: '.')}$tail');
        continue;
      }

      out.writeln(line);
    }

    return out.toString();
  }

  static Future<String?> createShiftedTempSubtitleFile({
    required String rawContent,
    required String fileName,
    required int offsetMs,
  }) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final subDir = Directory(p.join(tempDir.path, 'v2a_subs'));
      if (!await subDir.exists()) await subDir.create(recursive: true);

      final ext = p.extension(fileName).toLowerCase();
      final isVtt = ext == '.vtt';
      final shifted = shiftSubtitleContent(
        rawContent,
        offsetMs: offsetMs,
        isVtt: isVtt,
      );
      final target = File(
        p.join(
          subDir.path,
          'shifted_${fileName.hashCode.abs()}_$offsetMs${isVtt ? '.vtt' : '.srt'}',
        ),
      );
      await target.writeAsString(shifted, flush: true);
      return target.path;
    } catch (_) {
      return null;
    }
  }

  static int _parseTimestampMs(String token) {
    final normalized = token.trim().replaceAll(',', '.');
    final dotIdx = normalized.lastIndexOf('.');
    final hms = dotIdx >= 0 ? normalized.substring(0, dotIdx) : normalized;
    final msPart = dotIdx >= 0 ? normalized.substring(dotIdx + 1) : '0';
    final parts = hms.split(':').map((e) => int.tryParse(e) ?? 0).toList();
    int h = 0, m = 0, s = 0;
    if (parts.length == 3) {
      h = parts[0];
      m = parts[1];
      s = parts[2];
    } else if (parts.length == 2) {
      m = parts[0];
      s = parts[1];
    }
    final ms = int.tryParse(msPart.padRight(3, '0').substring(0, 3)) ?? 0;
    return (((h * 60 + m) * 60 + s) * 1000) + ms;
  }

  static String _formatMs(int totalMs, {String msSep = ','}) {
    final clamped = totalMs.clamp(0, 359999999);
    final ms = clamped % 1000;
    final totalSec = clamped ~/ 1000;
    final s = totalSec % 60;
    final m = (totalSec ~/ 60) % 60;
    final h = totalSec ~/ 3600;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}'
        '$msSep${ms.toString().padLeft(3, '0')}';
  }
}
