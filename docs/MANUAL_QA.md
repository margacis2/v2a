# V2A 1.3.0+2400 — Manual QA Checklist

**Device:** `TECNO_KI8` (Android 13, `arm64-v8a`, 8 GB RAM)

- [ ] **Home**: Verify single large `Choose video` button, `Batch` / `Trimmer` / `Presets` single-line buttons, no RAM/FFmpeg strip, and `Recent conversions` empty/populated state.
- [ ] **Presets Sheet**: Tap `Presets` → verify all presets display with one-line descriptions and open file picker cleanly.
- [ ] **Convert Flow**: Pick video → choose format/preset → convert → verify progress updates and output file plays.
- [ ] **Cancel Conversion**: Start conversion → tap Cancel → verifies `.tmp` cleanup and UI reset.
- [ ] **History**: Search, tap to play, share, delete record/file.
- [ ] **Audio Player**: Play audio, seek, adjust speed, stop/close.
- [ ] **Trimmer**: Drag handles, nudge start/end, preview selection, export.
- [ ] **Settings**: Toggle Light/Dark/System theme, output folder, defaults.
- [ ] **Rotation & Text Scale**: Rotate phone & test large font scale without overflow.
