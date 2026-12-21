import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v2a/core/design_tokens.dart';
import 'package:v2a/providers/app_state_provider.dart';
import 'package:v2a/screens/home_screen.dart';
import 'package:v2a/services/job_queue_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('V2A 1.3.0 UI/UX Design Tokens & HomeScreen', () {
    test('V2ADesignTokens follow 4/8/12/16/24 spacing and 12/16/24 radii', () {
      expect(V2ADesignTokens.s4, equals(4.0));
      expect(V2ADesignTokens.s8, equals(8.0));
      expect(V2ADesignTokens.s12, equals(12.0));
      expect(V2ADesignTokens.s16, equals(16.0));
      expect(V2ADesignTokens.s24, equals(24.0));
      expect(V2ADesignTokens.radiusSm, equals(12.0));
      expect(V2ADesignTokens.radiusMd, equals(16.0));
      expect(V2ADesignTokens.radiusLg, equals(24.0));
      expect(V2ADesignTokens.minTouchTarget, equals(48.0));
    });

    testWidgets('HomeScreen renders Choose video, Batch, Trimmer, Presets without RAM/FFmpeg strip', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AppStateProvider()),
            ChangeNotifierProvider(create: (_) => JobQueueService()),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Choose video'), findsOneWidget);
      expect(find.text('Batch'), findsOneWidget);
      expect(find.text('Trimmer'), findsOneWidget);
      expect(find.text('Presets'), findsOneWidget);
      expect(find.text('Recent conversions'), findsOneWidget);
      expect(find.textContaining('RAM:'), findsNothing);
      expect(find.textContaining('FFmpeg Ready'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
