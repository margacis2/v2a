#ifndef V2A_DSP_H
#define V2A_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define V2A_EXPORT __declspec(dllexport)
#else
#define V2A_EXPORT __attribute__((visibility("default")))
#endif

typedef struct V2aDspConfig {
    int32_t enable_rnnoise;       // 1 = run RNNoise denoiser, 0 = skip
    float rnnoise_strength;       // 0.0 .. 1.0 wet/dry blend
    float highpass_hz;            // 0 = off, typical 60..120 Hz rumble filter
    float clarity_db;             // Presence peak at 3.2 kHz (-12..+12 dB)
    float warmth_db;              // Low-shelf at 180 Hz (-12..+12 dB)
    float gain_db;                // Output gain (-24..+24 dB)
    float compress_ratio;         // 1.0 = off, 2.0..6.0 = dynamic compression
    float normalize_peak_db;      // 0.0 = off, e.g. -1.0 = normalize peak to -1 dBFS
    int32_t trim_silence;         // 1 = trim leading/trailing silence
    float silence_threshold_db;   // e.g. -45.0 dBFS
    const char* weights_path;     // Path to downloaded RNNoise weights_blob.bin
} V2aDspConfig;

V2A_EXPORT int32_t v2a_dsp_version(void);

V2A_EXPORT int32_t v2a_pcm_peaks_i16(
    const int16_t* samples,
    int32_t sample_count,
    int32_t channels,
    float* out_peaks,
    int32_t out_count
);

V2A_EXPORT int32_t v2a_dsp_process_wav(
    const char* in_wav_path,
    const char* out_wav_path,
    const V2aDspConfig* config,
    volatile int32_t* cancel_flag
);

#ifdef __cplusplus
}
#endif

#endif // V2A_DSP_H
