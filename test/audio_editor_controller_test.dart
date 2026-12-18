import 'package:flutter_test/flutter_test.dart';
import 'package:v2a/services/audio_editor_controller.dart';

void main() {
  group('AudioEditorController', () {
    test('supports regions, split, fades, undo/redo, and timestamp parsing', () {
      final ctrl = AudioEditorController();
      ctrl.initialize(30000); // 30s

      expect(ctrl.regions.length, equals(1));
      expect(ctrl.activeRegion?.startMs, equals(0));
      expect(ctrl.activeRegion?.endMs, equals(30000));
      expect(ctrl.canUndo, isFalse);

      // Update bounds & fades
      ctrl.updateActiveRegionBounds(startMs: 2000, endMs: 22000);
      ctrl.updateActiveFades(fadeInSec: 1.5, fadeOutSec: 2.0);
      expect(ctrl.canUndo, isTrue);
      expect(ctrl.activeRegion?.durationMs, equals(20000));
      expect(ctrl.activeRegion?.fadeInSec, equals(1.5));

      // Split at 12000ms
      final didSplit = ctrl.splitActiveRegionAt(12000);
      expect(didSplit, isTrue);
      expect(ctrl.regions.length, equals(2));
      expect(ctrl.regions[0].startMs, equals(2000));
      expect(ctrl.regions[0].endMs, equals(12000));
      expect(ctrl.regions[1].startMs, equals(12000));
      expect(ctrl.regions[1].endMs, equals(22000));

      // Reject split too close to region edges
      ctrl.selectRegion(0);
      expect(ctrl.splitActiveRegionAt(2050), isFalse);

      // Undo split & redo split
      ctrl.undo();
      expect(ctrl.regions.length, equals(1));
      expect(ctrl.canRedo, isTrue);

      ctrl.redo();
      expect(ctrl.regions.length, equals(2));

      // Add & delete region
      ctrl.addRegion(startMs: 23000, endMs: 28000);
      expect(ctrl.regions.length, equals(3));
      ctrl.deleteActiveRegion();
      expect(ctrl.regions.length, equals(2));

      // Zoom clamp
      ctrl.setZoom(50.0);
      expect(ctrl.zoomFactor, equals(20.0));
      ctrl.setZoom(0.2);
      expect(ctrl.zoomFactor, equals(1.0));

      // Timestamp formatting and parsing
      expect(AudioEditorController.formatMs(65123), equals('01:05.123'));
      expect(AudioEditorController.formatMs(3661005), equals('01:01:01.005'));
      expect(AudioEditorController.parseTimestampMs('01:05.123'), equals(65123));
      expect(AudioEditorController.parseTimestampMs('12.5'), equals(12500));
      expect(AudioEditorController.parseTimestampMs('bad'), isNull);

      ctrl.dispose();
    });
  });
}
