# V2A 1.3.0 — UI Baseline & Performance Measurements

**Device:** `TECNO_KI8` (`098263138D020928`) · Android 13 (API 33) · `arm64-v8a` · 8 GB RAM

## Phase 1 Baseline (`1.2.4+2300` restored `1.2.3`)

| Metric | Value | Notes |
|---|---|---|
| **TOTAL PSS** | `147,063 KB` (`143.6 MB`) | `dumpsys meminfo com.v2a.converter.v2a` |
| **TOTAL RSS** | `266,152 KB` (`259.9 MB`) | `dumpsys meminfo com.v2a.converter.v2a` |
| **SWAP PSS** | `108 KB` | |
| **Total frames rendered (gfxinfo)** | `3` | Flutter renders on `SurfaceView` via Impeller OpenGLES |
| **Janky frames (gfxinfo)** | `2 (66.67%)` | Android view-root only (small sample) |
| **50th / 90th / 95th / 99th percentile** | `25ms / 36ms / 36ms / 36ms` | |

## Phase 7 Final (`1.3.0+2400`)

| Metric | Baseline (`1.2.4`) | Final (`1.3.0`) | Delta |
|---|---|---|---|
| **TOTAL PSS** | `147,063 KB` (`143.6 MB`) | **`130,372 KB` (`127.3 MB`)** | **`-16,691 KB` (`-11.3%`)** |
| **TOTAL RSS** | `266,152 KB` (`259.9 MB`) | **`246,524 KB` (`240.7 MB`)** | **`-19,628 KB`** |
| **Janky frames (gfxinfo)** | `2 / 3 (66.67%)` | **`1 / 2 (50.00%)`** | Lower |
| **90th / 95th percentile (gfxinfo)** | `36ms / 36ms` | **`27ms / 27ms`** | **`-9ms`** |
