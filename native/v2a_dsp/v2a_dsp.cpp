#include "v2a_dsp.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

extern "C" {
#include "rnnoise/rnnoise.h"
}

namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kDenormal = 1e-24f;
constexpr int kRnnoiseRate = 48000;
constexpr int kRnnoiseFrame = 480;

inline float flush_denormal(float x) {
    return (std::fabs(x) < kDenormal) ? 0.0f : x;
}

inline float db_to_lin(float db) {
    return std::pow(10.0f, db / 20.0f);
}

struct Biquad {
    float b0 = 1.0f, b1 = 0.0f, b2 = 0.0f;
    float a1 = 0.0f, a2 = 0.0f;
    float z1 = 0.0f, z2 = 0.0f;
    bool active = false;

    void reset() {
        z1 = 0.0f;
        z2 = 0.0f;
    }

    void set_highpass(float fs, float fc, float q = 0.70710678f) {
        if (fc <= 1.0f || fc >= fs * 0.45f) {
            active = false;
            return;
        }
        const float w0 = 2.0f * kPi * fc / fs;
        const float cos_w0 = std::cos(w0);
        const float alpha = std::sin(w0) / (2.0f * q);
        const float a0 = 1.0f + alpha;
        b0 = ((1.0f + cos_w0) * 0.5f) / a0;
        b1 = -(1.0f + cos_w0) / a0;
        b2 = ((1.0f + cos_w0) * 0.5f) / a0;
        a1 = (-2.0f * cos_w0) / a0;
        a2 = (1.0f - alpha) / a0;
        active = true;
    }

    void set_peaking(float fs, float fc, float gain_db, float q = 1.0f) {
        if (std::fabs(gain_db) < 0.05f || fc <= 1.0f || fc >= fs * 0.45f) {
            active = false;
            return;
        }
        const float A = std::pow(10.0f, gain_db / 40.0f);
        const float w0 = 2.0f * kPi * fc / fs;
        const float cos_w0 = std::cos(w0);
        const float alpha = std::sin(w0) / (2.0f * q);
        const float a0 = 1.0f + alpha / A;
        b0 = (1.0f + alpha * A) / a0;
        b1 = (-2.0f * cos_w0) / a0;
        b2 = (1.0f - alpha * A) / a0;
        a1 = (-2.0f * cos_w0) / a0;
        a2 = (1.0f - alpha / A) / a0;
        active = true;
    }

    void set_lowshelf(float fs, float fc, float gain_db, float slope = 0.75f) {
        if (std::fabs(gain_db) < 0.05f || fc <= 1.0f || fc >= fs * 0.45f) {
            active = false;
            return;
        }
        const float A = std::pow(10.0f, gain_db / 40.0f);
        const float w0 = 2.0f * kPi * fc / fs;
        const float cos_w0 = std::cos(w0);
        const float sin_w0 = std::sin(w0);
        const float alpha = sin_w0 * 0.5f * std::sqrt((A + 1.0f / A) * (1.0f / slope - 1.0f) + 2.0f);
        const float two_sqrt_a_alpha = 2.0f * std::sqrt(A) * alpha;
        const float a0 = (A + 1.0f) + (A - 1.0f) * cos_w0 + two_sqrt_a_alpha;
        b0 = (A * ((A + 1.0f) - (A - 1.0f) * cos_w0 + two_sqrt_a_alpha)) / a0;
        b1 = (2.0f * A * ((A - 1.0f) - (A + 1.0f) * cos_w0)) / a0;
        b2 = (A * ((A + 1.0f) - (A - 1.0f) * cos_w0 - two_sqrt_a_alpha)) / a0;
        a1 = (-2.0f * ((A - 1.0f) + (A + 1.0f) * cos_w0)) / a0;
        a2 = ((A + 1.0f) + (A - 1.0f) * cos_w0 - two_sqrt_a_alpha) / a0;
        active = true;
    }

    inline float process(float x) {
        if (!active) return x;
        const float y = b0 * x + z1;
        z1 = flush_denormal(b1 * x - a1 * y + z2);
        z2 = flush_denormal(b2 * x - a2 * y);
        return y;
    }
};

struct WavInfo {
    uint16_t audio_format = 0;
    uint16_t channels = 0;
    uint32_t sample_rate = 0;
    uint16_t bits_per_sample = 0;
    uint32_t data_offset = 0;
    uint32_t data_bytes = 0;
};

bool read_u16_le(FILE* f, uint16_t& out) {
    uint8_t b[2];
    if (std::fread(b, 1, 2, f) != 2) return false;
    out = static_cast<uint16_t>(b[0] | (b[1] << 8));
    return true;
}

bool read_u32_le(FILE* f, uint32_t& out) {
    uint8_t b[4];
    if (std::fread(b, 1, 4, f) != 4) return false;
    out = static_cast<uint32_t>(b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24));
    return true;
}

void write_u16_le(uint8_t* dst, uint16_t v) {
    dst[0] = static_cast<uint8_t>(v & 0xFF);
    dst[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
}

void write_u32_le(uint8_t* dst, uint32_t v) {
    dst[0] = static_cast<uint8_t>(v & 0xFF);
    dst[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
    dst[2] = static_cast<uint8_t>((v >> 16) & 0xFF);
    dst[3] = static_cast<uint8_t>((v >> 24) & 0xFF);
}

bool parse_wav_header(FILE* f, WavInfo& info) {
    char id[4];
    uint32_t riff_size = 0;
    if (std::fread(id, 1, 4, f) != 4 || std::memcmp(id, "RIFF", 4) != 0) return false;
    if (!read_u32_le(f, riff_size)) return false;
    if (std::fread(id, 1, 4, f) != 4 || std::memcmp(id, "WAVE", 4) != 0) return false;

    bool found_fmt = false;
    bool found_data = false;
    while (std::fread(id, 1, 4, f) == 4) {
        uint32_t chunk_size = 0;
        if (!read_u32_le(f, chunk_size)) break;
        if (std::memcmp(id, "fmt ", 4) == 0 && chunk_size >= 16) {
            uint16_t block_align = 0;
            uint32_t byte_rate = 0;
            if (!read_u16_le(f, info.audio_format)) return false;
            if (!read_u16_le(f, info.channels)) return false;
            if (!read_u32_le(f, info.sample_rate)) return false;
            if (!read_u32_le(f, byte_rate)) return false;
            if (!read_u16_le(f, block_align)) return false;
            if (!read_u16_le(f, info.bits_per_sample)) return false;
            if (chunk_size > 16) {
                std::fseek(f, static_cast<long>(chunk_size - 16), SEEK_CUR);
            }
            found_fmt = true;
        } else if (std::memcmp(id, "data", 4) == 0) {
            info.data_offset = static_cast<uint32_t>(std::ftell(f));
            info.data_bytes = chunk_size;
            found_data = true;
            break;
        } else {
            std::fseek(f, static_cast<long>(chunk_size + (chunk_size & 1)), SEEK_CUR);
        }
    }
    return found_fmt && found_data && info.audio_format == 1 && info.bits_per_sample == 16 &&
           info.channels >= 1 && info.channels <= 8 && info.sample_rate >= 8000;
}

void write_wav_header(FILE* f, uint16_t channels, uint32_t sample_rate, uint32_t data_bytes) {
    uint8_t hdr[44];
    std::memcpy(hdr + 0, "RIFF", 4);
    write_u32_le(hdr + 4, 36 + data_bytes);
    std::memcpy(hdr + 8, "WAVE", 4);
    std::memcpy(hdr + 12, "fmt ", 4);
    write_u32_le(hdr + 16, 16);
    write_u16_le(hdr + 20, 1);
    write_u16_le(hdr + 22, channels);
    write_u32_le(hdr + 24, sample_rate);
    write_u32_le(hdr + 28, sample_rate * channels * 2);
    write_u16_le(hdr + 32, channels * 2);
    write_u16_le(hdr + 34, 16);
    std::memcpy(hdr + 36, "data", 4);
    write_u32_le(hdr + 40, data_bytes);
    std::fseek(f, 0, SEEK_SET);
    std::fwrite(hdr, 1, 44, f);
}

void linear_resample(const std::vector<float>& in, std::vector<float>& out, uint32_t in_rate, uint32_t out_rate) {
    if (in.empty() || in_rate == out_rate) {
        out = in;
        return;
    }
    const double ratio = static_cast<double>(in_rate) / static_cast<double>(out_rate);
    const size_t out_len = std::max<size_t>(1, static_cast<size_t>(std::llround(in.size() / ratio)));
    out.resize(out_len);
    for (size_t i = 0; i < out_len; ++i) {
        const double src_pos = i * ratio;
        const size_t idx0 = static_cast<size_t>(src_pos);
        const size_t idx1 = std::min(idx0 + 1, in.size() - 1);
        const float frac = static_cast<float>(src_pos - idx0);
        out[i] = in[idx0] * (1.0f - frac) + in[idx1] * frac;
    }
}

void run_rnnoise_channel(
    std::vector<float>& samples_norm,
    uint32_t sample_rate,
    float strength,
    RNNModel* model,
    volatile int32_t* cancel_flag
) {
    if (samples_norm.empty() || strength <= 0.001f) return;
    DenoiseState* st = rnnoise_create(model);
    if (!st) return;

    std::vector<float> work_48k;
    if (sample_rate == kRnnoiseRate) {
        work_48k = samples_norm;
    } else {
        linear_resample(samples_norm, work_48k, sample_rate, kRnnoiseRate);
    }

    float in_frame[kRnnoiseFrame];
    float out_frame[kRnnoiseFrame];
    const size_t total = work_48k.size();
    for (size_t pos = 0; pos < total; pos += kRnnoiseFrame) {
        if (cancel_flag && *cancel_flag != 0) break;
        const size_t n = std::min<size_t>(kRnnoiseFrame, total - pos);
        for (size_t i = 0; i < n; ++i) {
            in_frame[i] = work_48k[pos + i] * 32767.0f;
        }
        for (size_t i = n; i < kRnnoiseFrame; ++i) {
            in_frame[i] = 0.0f;
        }
        rnnoise_process_frame(st, out_frame, in_frame);
        for (size_t i = 0; i < n; ++i) {
            work_48k[pos + i] = out_frame[i] / 32767.0f;
        }
    }
    rnnoise_destroy(st);

    std::vector<float> denoised_orig;
    if (sample_rate == kRnnoiseRate) {
        denoised_orig = std::move(work_48k);
    } else {
        linear_resample(work_48k, denoised_orig, kRnnoiseRate, sample_rate);
    }

    const float wet = std::clamp(strength, 0.0f, 1.0f);
    const float dry = 1.0f - wet;
    const size_t count = std::min(samples_norm.size(), denoised_orig.size());
    for (size_t i = 0; i < count; ++i) {
        samples_norm[i] = samples_norm[i] * dry + denoised_orig[i] * wet;
    }
}

} // namespace

extern "C" {

V2A_EXPORT int32_t v2a_dsp_version(void) {
    return 202;
}

V2A_EXPORT int32_t v2a_pcm_peaks_i16(
    const int16_t* samples,
    int32_t sample_count,
    int32_t channels,
    float* out_peaks,
    int32_t out_count
) {
    if (!samples || !out_peaks || sample_count <= 0 || channels <= 0 || out_count <= 0) {
        return -1;
    }
    const int32_t total_frames = sample_count / channels;
    if (total_frames <= 0) return -2;

    const int32_t bins = std::min(out_count, total_frames);
    const double frames_per_bin = static_cast<double>(total_frames) / static_cast<double>(bins);

    for (int32_t b = 0; b < bins; ++b) {
        const int32_t start = static_cast<int32_t>(b * frames_per_bin);
        const int32_t end = std::min(total_frames, static_cast<int32_t>((b + 1) * frames_per_bin));
        float peak = 0.0f;
        for (int32_t f = start; f < end; ++f) {
            const int32_t base = f * channels;
            for (int32_t c = 0; c < channels; ++c) {
                const float v = std::fabs(static_cast<float>(samples[base + c])) / 32768.0f;
                if (v > peak) peak = v;
            }
        }
        out_peaks[b] = flush_denormal(std::clamp(peak, 0.0f, 1.0f));
    }
    return bins;
}

V2A_EXPORT int32_t v2a_dsp_process_wav(
    const char* in_wav_path,
    const char* out_wav_path,
    const V2aDspConfig* config,
    volatile int32_t* cancel_flag
) {
    if (!in_wav_path || !out_wav_path || !config) return -1;

    FILE* fin = std::fopen(in_wav_path, "rb");
    if (!fin) return -2;

    WavInfo info;
    if (!parse_wav_header(fin, info)) {
        std::fclose(fin);
        return -3;
    }

    RNNModel* rnn_model = nullptr;
    if (config->enable_rnnoise != 0) {
        if (!config->weights_path || config->weights_path[0] == '\0') {
            std::fclose(fin);
            return -10;
        }
        rnn_model = rnnoise_model_from_filename(config->weights_path);
        if (!rnn_model) {
            std::fclose(fin);
            return -11;
        }
    }

    const uint32_t total_frames = info.data_bytes / (info.channels * 2);
    if (total_frames == 0) {
        if (rnn_model) rnnoise_model_free(rnn_model);
        std::fclose(fin);
        return -4;
    }

    std::vector<int16_t> raw(static_cast<size_t>(total_frames) * info.channels);
    std::fseek(fin, static_cast<long>(info.data_offset), SEEK_SET);
    const size_t read_items = std::fread(raw.data(), sizeof(int16_t), raw.size(), fin);
    std::fclose(fin);

    const uint32_t actual_frames = static_cast<uint32_t>(read_items / info.channels);
    if (actual_frames == 0) {
        if (rnn_model) rnnoise_model_free(rnn_model);
        return -5;
    }

    std::vector<std::vector<float>> ch_bufs(info.channels, std::vector<float>(actual_frames));
    for (uint32_t f = 0; f < actual_frames; ++f) {
        for (uint16_t c = 0; c < info.channels; ++c) {
            ch_bufs[c][f] = static_cast<float>(raw[f * info.channels + c]) / 32768.0f;
        }
    }
    raw.clear();
    raw.shrink_to_fit();

    if (cancel_flag && *cancel_flag != 0) {
        if (rnn_model) rnnoise_model_free(rnn_model);
        return -99;
    }

    const float fs = static_cast<float>(info.sample_rate);
    const float gain_lin = db_to_lin(std::clamp(config->gain_db, -24.0f, 24.0f));
    const float comp_ratio = std::clamp(config->compress_ratio, 1.0f, 8.0f);
    const float comp_thresh = db_to_lin(-18.0f);
    const float env_attack = std::exp(-1.0f / (0.010f * fs));
    const float env_release = std::exp(-1.0f / (0.120f * fs));

    for (uint16_t c = 0; c < info.channels; ++c) {
        if (cancel_flag && *cancel_flag != 0) {
            if (rnn_model) rnnoise_model_free(rnn_model);
            return -99;
        }

        if (rnn_model) {
            run_rnnoise_channel(ch_bufs[c], info.sample_rate, config->rnnoise_strength, rnn_model, cancel_flag);
        }

        Biquad hp, clarity, warmth;
        hp.set_highpass(fs, config->highpass_hz);
        clarity.set_peaking(fs, 3200.0f, config->clarity_db, 1.0f);
        warmth.set_lowshelf(fs, 180.0f, config->warmth_db);

        float env = 0.0f;
        for (uint32_t f = 0; f < actual_frames; ++f) {
            float x = ch_bufs[c][f];
            x = hp.process(x);
            x = warmth.process(x);
            x = clarity.process(x);

            if (comp_ratio > 1.01f) {
                const float ax = std::fabs(x);
                const float coef = (ax > env) ? env_attack : env_release;
                env = flush_denormal(coef * env + (1.0f - coef) * ax);
                if (env > comp_thresh) {
                    const float over_db = 20.0f * std::log10(env / comp_thresh);
                    const float reduced_db = over_db * (1.0f - 1.0f / comp_ratio);
                    x *= db_to_lin(-reduced_db);
                }
            }
            ch_bufs[c][f] = x * gain_lin;
        }
    }

    if (rnn_model) rnnoise_model_free(rnn_model);

    if (cancel_flag && *cancel_flag != 0) return -99;

    // Peak normalization if requested (normalize_peak_db < 0.0f)
    if (config->normalize_peak_db < -0.05f && config->normalize_peak_db >= -24.0f) {
        float peak = 0.0f;
        for (uint16_t c = 0; c < info.channels; ++c) {
            for (uint32_t f = 0; f < actual_frames; ++f) {
                peak = std::max(peak, std::fabs(ch_bufs[c][f]));
            }
        }
        if (peak > 1e-6f) {
            const float target = db_to_lin(config->normalize_peak_db);
            const float scale = std::min(target / peak, 16.0f);
            for (uint16_t c = 0; c < info.channels; ++c) {
                for (uint32_t f = 0; f < actual_frames; ++f) {
                    ch_bufs[c][f] *= scale;
                }
            }
        }
    }

    uint32_t start_frame = 0;
    uint32_t end_frame = actual_frames;
    if (config->trim_silence != 0) {
        const float thresh = db_to_lin(std::clamp(config->silence_threshold_db, -80.0f, -10.0f));
        while (start_frame < actual_frames) {
            float m = 0.0f;
            for (uint16_t c = 0; c < info.channels; ++c) {
                m = std::max(m, std::fabs(ch_bufs[c][start_frame]));
            }
            if (m >= thresh) break;
            ++start_frame;
        }
        while (end_frame > start_frame) {
            float m = 0.0f;
            for (uint16_t c = 0; c < info.channels; ++c) {
                m = std::max(m, std::fabs(ch_bufs[c][end_frame - 1]));
            }
            if (m >= thresh) break;
            --end_frame;
        }
        if (end_frame <= start_frame) {
            start_frame = 0;
            end_frame = actual_frames;
        }
    }

    const uint32_t out_frames = end_frame - start_frame;
    const uint32_t out_data_bytes = out_frames * info.channels * 2;

    FILE* fout = std::fopen(out_wav_path, "wb");
    if (!fout) return -6;
    write_wav_header(fout, info.channels, info.sample_rate, out_data_bytes);

    std::vector<int16_t> out_interleaved(4096 * info.channels);
    uint32_t written = 0;
    while (written < out_frames) {
        if (cancel_flag && *cancel_flag != 0) {
            std::fclose(fout);
            std::remove(out_wav_path);
            return -99;
        }
        const uint32_t chunk = std::min<uint32_t>(4096, out_frames - written);
        for (uint32_t i = 0; i < chunk; ++i) {
            const uint32_t src_f = start_frame + written + i;
            for (uint16_t c = 0; c < info.channels; ++c) {
                // Soft tanh limiter above 0.98 to prevent harsh digital clipping
                float s = ch_bufs[c][src_f];
                if (std::fabs(s) > 0.98f) {
                    s = std::tanh(s);
                }
                const float clamped = std::clamp(s, -1.0f, 1.0f);
                out_interleaved[i * info.channels + c] = static_cast<int16_t>(std::lrintf(clamped * 32767.0f));
            }
        }
        std::fwrite(out_interleaved.data(), sizeof(int16_t), chunk * info.channels, fout);
        written += chunk;
    }

    std::fclose(fout);
    return 0;
}

} // extern "C"
