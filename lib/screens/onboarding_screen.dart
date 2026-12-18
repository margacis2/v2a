import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../services/media_repository.dart';
import 'main_navigation_shell.dart';

class OnboardingStep {
  final IconData icon;
  final String title;
  final String description;
  final String badge;

  const OnboardingStep({
    required this.icon,
    required this.title,
    required this.description,
    required this.badge,
  });
}

class OnboardingScreen extends StatefulWidget {
  final bool isReplay;
  const OnboardingScreen({super.key, this.isReplay = false});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _requestingPermission = false;

  final List<OnboardingStep> _steps = const [
    OnboardingStep(
      icon: Icons.perm_media_rounded,
      badge: 'Step 1 of 5',
      title: 'Private In-App Media Library',
      description:
          'Browse your device videos, audio files, folders, and external SAF documents directly inside V2A. Grant media access below whenever ready — one imported file stays shared across Convert, Edit, and Metadata.',
    ),
    OnboardingStep(
      icon: Icons.video_settings_rounded,
      badge: 'Step 2 of 5',
      title: 'Media3 Player & Stream Inspection',
      description:
          'Inspect resolution, bitrates, audio tracks, and subtitles automatically. Watch videos with 0.25x–2.0x speed, external SRT/VTT/ASS subtitles, track switching, gestures, and Picture-in-Picture.',
    ),
    OnboardingStep(
      icon: Icons.flash_on_rounded,
      badge: 'Step 3 of 5',
      title: 'Smart Conversion & Studio',
      description:
          'Extract lossless streams directly without re-encoding when compatible, or encode MP3, AAC, M4A, WAV, FLAC, OGG, Opus, and AIFF with real waveform trimming, 10-band EQ, and tag editing.',
    ),
    OnboardingStep(
      icon: Icons.security_rounded,
      badge: 'Step 4 of 5',
      title: 'Never Overwrite Protection',
      description:
          'Your existing media is 100% safe. V2A automatically resolves duplicate names (Movie.mp3, Movie (1).mp3) and uses atomic file staging to guarantee zero data loss.',
    ),
    OnboardingStep(
      icon: Icons.music_note_rounded,
      badge: 'Step 5 of 5',
      title: 'Audio Player & Persistent Queue',
      description:
          'Play converted tracks with seekable waveform scrubbing, queue controls, background playback, and lock-screen controls while batch conversions continue reliably.',
    ),
  ];

  Future<void> _grantMediaAccess() async {
    if (_requestingPermission) return;
    setState(() => _requestingPermission = true);
    try {
      final repo = MediaRepository();
      await repo.init(autoScanIfPermitted: false);
      await repo.requestMediaPermissions(includeNotifications: true);
    } finally {
      if (mounted) {
        setState(() => _requestingPermission = false);
      }
    }
  }

  void _finishOnboarding() async {
    final appState = Provider.of<AppStateProvider>(context, listen: false);
    await appState.setOnboardingCompleted(true);
    if (!mounted) return;

    if (widget.isReplay) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainNavigationShell()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return PopScope(
      canPop: _currentPage == 0 && widget.isReplay,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_currentPage > 0) {
          _pageController.previousPage(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOut,
          );
        } else if (widget.isReplay) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar with Skip button
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.audiotrack, size: 20, color: Colors.white),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'V2A Converter',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _finishOnboarding,
                    child: Text(widget.isReplay ? 'Close' : 'Skip'),
                  ),
                ],
              ),
            ),

            // Page View
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _steps.length,
                onPageChanged: (index) {
                  setState(() => _currentPage = index);
                },
                itemBuilder: (context, index) {
                  final step = _steps[index];
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              step.badge,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          Container(
                            width: 110,
                            height: 110,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  theme.colorScheme.primary.withValues(alpha: 0.25),
                                  theme.colorScheme.primary.withValues(alpha: 0.04),
                                ],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                step.icon,
                                size: 56,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            step.title,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              fontSize: 20,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            step.description,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: isDark ? Colors.grey[400] : Colors.grey[700],
                              height: 1.4,
                              fontSize: 14,
                            ),
                          ),
                          if (index == 0 && Platform.isAndroid) ...[
                            const SizedBox(height: 18),
                            ListenableBuilder(
                              listenable: MediaRepository(),
                              builder: (context, _) {
                                final hasAccess =
                                    MediaRepository().permissionStatus.hasAnyMediaAccess;
                                if (hasAccess) {
                                  return const Chip(
                                    avatar: Icon(
                                      Icons.check_circle_rounded,
                                      size: 18,
                                      color: Colors.green,
                                    ),
                                    label: Text('Media library access granted'),
                                  );
                                }
                                return FilledButton.tonalIcon(
                                  onPressed:
                                      _requestingPermission ? null : _grantMediaAccess,
                                  icon: _requestingPermission
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Icon(Icons.folder_open_rounded),
                                  label: const Text('Grant Media Access (Optional Now)'),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // Indicator Dots & Controls
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_steps.length, (index) {
                      final isActive = index == _currentPage;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        height: 6,
                        width: isActive ? 24 : 6,
                        decoration: BoxDecoration(
                          color: isActive
                              ? theme.colorScheme.primary
                              : (isDark ? Colors.grey[700] : Colors.grey[300]),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      if (_currentPage > 0)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              _pageController.previousPage(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeInOut,
                              );
                            },
                            child: const Text('Back'),
                          ),
                        ),
                      if (_currentPage > 0) const SizedBox(width: 16),
                      Expanded(
                        flex: _currentPage > 0 ? 1 : 2,
                        child: ElevatedButton(
                          onPressed: () {
                            if (_currentPage < _steps.length - 1) {
                              _pageController.nextPage(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeInOut,
                              );
                            } else {
                              _finishOnboarding();
                            }
                          },
                          child: Text(_currentPage == _steps.length - 1 ? 'Get Started' : 'Next'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

