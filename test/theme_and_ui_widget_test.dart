import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:v2a/models/audio_processing_config.dart';
import 'package:v2a/providers/app_state_provider.dart';
import 'package:v2a/screens/main_navigation_shell.dart';
import 'package:v2a/screens/settings_screen.dart';
import 'package:v2a/services/audio_editor_controller.dart';
import 'package:v2a/services/audio_player_service.dart';
import 'package:v2a/services/feedback_service.dart';
import 'package:v2a/services/github_update_service.dart';
import 'package:v2a/services/job_queue_service.dart';
import 'package:v2a/services/media_repository.dart';
import 'package:v2a/services/waveform_service.dart';
import 'package:v2a/theme/app_theme.dart';
import 'package:v2a/widgets/audio_processing_panel.dart';
import 'package:v2a/widgets/github_update_card.dart';
import 'package:v2a/widgets/waveform_editor_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrapWithProviders(Widget child) {
    final appState = AppStateProvider();
    final queue = JobQueueService();
    final feedback = FeedbackService();
    final player = AudioPlayerService();
    final updater = GitHubUpdateService();
    final repo = MediaRepository();

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppStateProvider>.value(value: appState),
        ChangeNotifierProvider<JobQueueService>.value(value: queue),
        ChangeNotifierProvider<FeedbackService>.value(value: feedback),
        ChangeNotifierProvider<AudioPlayerService>.value(value: player),
        ChangeNotifierProvider<GitHubUpdateService>.value(value: updater),
        ChangeNotifierProvider<MediaRepository>.value(value: repo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: appState.isAmoledBlack
            ? AppTheme.amoledDarkTheme
            : AppTheme.darkTheme,
        themeMode: appState.themeMode,
        home: child,
      ),
    );
  }

  group('Theme switching & V2A 2.0 Studio UI responsiveness', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({'v2a_onboarding_completed': true});
    });

    test('AppTheme defines distinct Light, Dark, and pure AMOLED Black themes', () {
      expect(AppTheme.lightTheme.brightness, equals(Brightness.light));
      expect(AppTheme.darkTheme.brightness, equals(Brightness.dark));
      expect(AppTheme.amoledDarkTheme.brightness, equals(Brightness.dark));
      expect(AppTheme.amoledDarkTheme.scaffoldBackgroundColor, equals(Colors.black));
    });

    test('AppStateProvider persists Light, Dark, AMOLED, and System theme modes', () async {
      final provider = AppStateProvider();
      await provider.init();

      await provider.setThemePreference(AppThemePreference.amoled);
      expect(provider.isAmoledBlack, isTrue);
      expect(provider.themeMode, equals(ThemeMode.dark));

      await provider.setThemePreference(AppThemePreference.light);
      expect(provider.isAmoledBlack, isFalse);
      expect(provider.themeMode, equals(ThemeMode.light));

      await provider.setThemePreference(AppThemePreference.system);
      expect(provider.themeMode, equals(ThemeMode.system));
    });

    testWidgets('MainNavigationShell renders 5 tabs, switches cleanly, and supports AppBar Back history without closing app', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(wrapWithProviders(const MainNavigationShell()));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Video'), findsOneWidget);
      expect(find.text('Audio'), findsWidgets);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Library'), findsOneWidget);

      await tester.tap(find.text('Video'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Video Studio'), findsOneWidget);
      expect(find.text('Videos & Player'), findsOneWidget);

      await tester.tap(find.text('Audio').last);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Audio Studio'), findsOneWidget);
      expect(find.text('Editor'), findsOneWidget);
      expect(find.text('Metadata'), findsOneWidget);

      await tester.tap(find.text('Tools'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Audio Tools'), findsOneWidget);

      await tester.tap(find.text('Library').last);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Media Library'), findsOneWidget);

      // AppBar back arrow steps back through tab history (Library -> Tools -> Audio)
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Audio Tools'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Audio Studio'), findsOneWidget);

      // Simulate Android system Back via Navigator.maybePop at Home root:
      // step back Video -> Home first
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Video Studio'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Home'), findsOneWidget);

      // Pressing system Back on Home root prompts double-back confirmation instead of immediate close
      final dynamic state = tester.state(find.byType(Navigator).first);
      await state.maybePop();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Press back again to exit V2A'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen and GitHubUpdateCard display 2.0.2+202, MIT License, margacis2/v2a and no removed developer attribution', (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(wrapWithProviders(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.scrollUntilVisible(find.byType(GitHubUpdateCard), 250);
      expect(find.byType(GitHubUpdateCard), findsOneWidget);
      await tester.scrollUntilVisible(find.text('MIT License'), 150);
      expect(find.text('MIT License'), findsOneWidget);
      expect(find.text('margacis2/v2a'), findsOneWidget);
      expect(find.textContaining('2.0.2'), findsWidgets);
      expect(find.textContaining('TAMILSELVAN'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AudioProcessingPanel & WaveformEditorWidget render authentic states without overflow', (tester) async {
      tester.view.physicalSize = const Size(340, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      var cfg = const AudioProcessingConfig(equalizerEnabled: true);
      final editor = AudioEditorController()..initialize(10000);
      addTearDown(editor.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  WaveformEditorWidget(
                    controller: editor,
                    waveform: const WaveformExtractionResult(
                      peaks: [0.2, 0.8, 0.5, 0.9, 0.3],
                      isAuthentic: true,
                    ),
                    isLoadingWaveform: false,
                    playheadMs: 2500,
                  ),
                  const SizedBox(height: 12),
                  AudioProcessingPanel(
                    config: cfg,
                    onChanged: (next) => cfg = next,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Bass Boost'), findsOneWidget);
      expect(find.text('Noise Reduction (FFmpeg FFT)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
