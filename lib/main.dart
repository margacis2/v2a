import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'desktop/desktop_app_shell.dart';
import 'models/app_info.dart';
import 'providers/app_state_provider.dart';
import 'screens/splash_screen.dart';
import 'services/audio_player_service.dart';
import 'services/feedback_service.dart';
import 'services/github_update_service.dart';
import 'services/job_queue_service.dart';
import 'services/media_repository.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Desktop window configuration (Windows, macOS & Linux)
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();

    const windowOptions = WindowOptions(
      size: Size(1280, 760),
      minimumSize: Size(1000, 650),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.normal,
      title: AppInfo.appTitle,
    );

    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  } else {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
  }

  final appState = AppStateProvider();
  final queueService = JobQueueService();
  final feedbackService = FeedbackService();
  final audioPlayerService = AudioPlayerService();
  final githubUpdateService = GitHubUpdateService();
  final mediaRepository = MediaRepository();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppStateProvider>.value(value: appState),
        ChangeNotifierProvider<JobQueueService>.value(value: queueService),
        ChangeNotifierProvider<FeedbackService>.value(value: feedbackService),
        ChangeNotifierProvider<AudioPlayerService>.value(value: audioPlayerService),
        ChangeNotifierProvider<GitHubUpdateService>.value(value: githubUpdateService),
        ChangeNotifierProvider<MediaRepository>.value(value: mediaRepository),
      ],
      child: const V2AApp(),
    ),
  );
}

class V2AApp extends StatelessWidget {
  const V2AApp({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppStateProvider>(context);
    final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

    return MaterialApp(
      title: AppInfo.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: appState.isAmoledBlack
          ? AppTheme.amoledDarkTheme
          : AppTheme.darkTheme,
      themeMode: appState.themeMode,
      home: isDesktop ? const DesktopAppShell() : const SplashScreen(),
    );
  }
}
