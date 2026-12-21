# V2A 1.4.0 — Smaller APKs, Smooth Transitions, 8 Themes & Haptics

**Version:** `1.4.0+2500` · **Branch:** `feat/1.4.0` · **Application ID:** `com.v2a.converter.v2a`

- **Size Optimization**: Built with R8 minify, `shrinkResources`, `--obfuscate`, and `--split-debug-info` (`arm64-v8a` `63.90 MB` → **`62.71 MB`**, `armeabi-v7a` `97.98 MB` → **`96.58 MB`**, `x86_64` `71.51 MB` → **`70.32 MB`**). Kept `ffmpeg_kit_flutter_new` (`full-gpl`) because `ffmpeg_kit_flutter_new_audio` is not published on pub.dev and `ffmpeg_kit_flutter_new_min` omits GPL encoders (`libmp3lame`, `libvorbis`, `libopus`).
- **Smooth Transitions**: Added built-in `PageTransitionsTheme` (`FadeForwardsPageTransitionsBuilder` on Android, `FadeUpwardsPageTransitionsBuilder` on desktop/iOS) and `themeAnimationDuration: 180 ms`.
- **8 Named Themes + AMOLED Black**: Added `System` / `Light` / `Dark` / `AMOLED Black` plus **Ocean, Forest, Sunset, Rose, Violet, Slate, Mint, Amber** accent themes with a live preview card in **Settings > Appearance & Haptics**, persisted via `shared_preferences`.
- **Haptics**: Added `lib/core/haptics.dart` (`tap`, `primary`, `success`, `error`, global toggle, `Light` / `Medium` / `Strong` intensity), a **Test haptics** button, and a system touch-feedback hint in Settings.
