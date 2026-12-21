import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v2a/core/design_tokens.dart';
import 'package:v2a/core/haptics.dart';
import 'package:v2a/providers/app_state_provider.dart';
import 'package:v2a/screens/settings_screen.dart';
import 'package:v2a/services/job_queue_service.dart';
import 'package:v2a/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('V2A 1.4.0 Themes, Transitions & Haptics', () {
    test('Defines 8 named Material 3 accent themes', () {
      expect(V2ADesignTokens.accentThemes.length, equals(8));
      final names = V2ADesignTokens.accentThemes.map((t) => t.name).toSet();
      expect(
        names,
        containsAll(['Ocean', 'Forest', 'Sunset', 'Rose', 'Violet', 'Slate', 'Mint', 'Amber']),
      );
    });

    test('AppStateProvider persists themeMode, AMOLED, accentThemeId, and haptics', () async {
      final p1 = AppStateProvider();
      await p1.init();
      await p1.setThemeMode(ThemeMode.dark);
      await p1.setAmoledBlack(true);
      await p1.setAccentThemeId('violet');
      await p1.setHapticsEnabled(false);
      await p1.setHapticStrength(HapticStrength.strong);

      final p2 = AppStateProvider();
      await p2.init();
      expect(p2.themeMode, equals(ThemeMode.dark));
      expect(p2.isAmoledBlack, isTrue);
      expect(p2.accentThemeId, equals('violet'));
      expect(p2.hapticsEnabled, isFalse);
      expect(p2.hapticStrength, equals(HapticStrength.strong));

      // Reset haptics back to default on
      await p2.setHapticsEnabled(true);
    });

    test('AppTheme.buildTheme builds light, dark, and AMOLED themes with PageTransitionsTheme', () {
      final light = AppTheme.buildTheme(brightness: Brightness.light);
      final dark = AppTheme.buildTheme(brightness: Brightness.dark, amoled: true);
      expect(light.brightness, equals(Brightness.light));
      expect(dark.scaffoldBackgroundColor, equals(const Color(0xFF000000)));
      expect(
        light.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<FadeForwardsPageTransitionsBuilder>(),
      );
    });

    testWidgets('SettingsScreen switches accent theme and displays Test haptics button', (tester) async {
      final appState = AppStateProvider();
      await appState.init();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppStateProvider>.value(value: appState),
            ChangeNotifierProvider(create: (_) => JobQueueService()),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('AMOLED Black'), findsOneWidget);
      expect(find.text('Forest'), findsOneWidget);
      expect(find.text('Test haptics'), findsOneWidget);

      await tester.tap(find.text('Forest'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(appState.accentThemeId, equals('forest'));
      expect(find.text('Preview: Forest theme active'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
