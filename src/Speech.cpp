#include "Speech.hpp"
#include "MicEcho.hpp"
#include "TranscriptTurns.hpp"
#include "whisper.h"
#include <algorithm>
#include <array>
#include <cstring>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <vector>

namespace {
// Silero v5.1.2 emits one speech probability per 512 samples at 16 kHz.
constexpr size_t vadWindow = 512;
using Activity = std::array<std::vector<float>, 2>;
Activity channelActivity(whisper_vad_context *vad, MicEcho &echo, std::vector<int16_t> &stereo) {
    echo.clean(stereo);
    Activity activity;
    std::vector<float> mono(stereo.size() / 2);
    for (int ch = 0; ch < 2; ++ch) {
        for (size_t i = 0; i < mono.size(); ++i) mono[i] = stereo[2*i + ch] / 32768.f;
        if (!whisper_vad_detect_speech(vad, mono.data(), static_cast<int>(mono.size())))
            throw std::runtime_error("Could not detect speaker activity");
        int n = whisper_vad_n_probs(vad);
        if (size_t(n) != (mono.size() + vadWindow - 1) / vadWindow)
            throw std::runtime_error("Unexpected Silero frame count");
        auto *probs = whisper_vad_probs(vad);
        activity[ch].assign(probs, probs + n);
    }
    return activity;
}

int speaker(const Activity &activity, size_t begin, size_t end) {
    double score[2]{};
    for (size_t pos = begin; pos < end;) {
        size_t frame = pos / vadWindow;
        size_t next = std::min(end, (frame + 1) * vadWindow);
        for (int ch = 0; ch < 2; ++ch) {
            double p = activity[ch][frame];
            if (p >= 0.5) score[ch] += p * (next - pos);
        }
        pos = next;
    }
    if (std::max(score[0], score[1]) < 0.05 * WHISPER_SAMPLE_RATE) return 2;
    if (score[0] > 1.5 * score[1]) return 0;
    if (score[1] > 1.5 * score[0]) return 1;
    return 2; // Don't invent a single speaker for ambiguous or overlapping speech.
}
}

std::string transcript(const char *modelPath, const char *vadPath, const char *wavPath) {
    std::ifstream in(wavPath, std::ios::binary);
    std::array<uint8_t, 44> h{};
    auto u32 = [&](int i) { uint32_t n; std::memcpy(&n, h.data() + i, 4); return n; };
    if (!in.read(reinterpret_cast<char *>(h.data()), h.size()) || memcmp(h.data(), "RIFF", 4) ||
        memcmp(h.data()+8, "WAVEfmt ", 8) || u32(16) != 16 || u32(20) != 0x00020001 ||
        u32(24) != WHISPER_SAMPLE_RATE || u32(32) != 0x00100004 || memcmp(h.data()+36, "data", 4) ||
        !u32(40) || u32(40) % 4) throw std::runtime_error("Expected a finalized CallRec stereo WAV");
    auto opts = whisper_context_default_params();
    std::unique_ptr<whisper_context, decltype(&whisper_free)> ctx(whisper_init_from_file_with_params(modelPath, opts), whisper_free);
    if (!ctx) throw std::runtime_error("Could not load the bundled Whisper model");
    std::unique_ptr<whisper_vad_context, decltype(&whisper_vad_free)> vad(
        whisper_vad_init_from_file_with_params(vadPath, whisper_vad_default_context_params()), whisper_vad_free);
    if (!vad) throw std::runtime_error("Could not load the bundled voice activity model");
    auto p = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH);
    p.beam_search.beam_size = 5;
    p.greedy.best_of = 5;
    p.language = "auto";
    p.no_context = true;
    p.n_max_text_ctx = 0;
    p.suppress_nst = true;
    p.vad = true;
    p.vad_model_path = vadPath;
    p.vad_params.min_speech_duration_ms = 0;
    p.vad_params.min_silence_duration_ms = 2000;
    p.vad_params.speech_pad_ms = 400;
    p.vad_params.samples_overlap = 0;
    p.print_progress = p.print_realtime = p.print_timestamps = false;
    MicEcho echo;
    callrec::TranscriptTurns turns;
    const uint32_t frames = u32(40) / 4;
    for (uint32_t left = frames; left;) {
        const uint32_t start = frames - left;
        auto n = std::min<uint32_t>(left, 120 * WHISPER_SAMPLE_RATE);
        std::vector<int16_t> stereo(n * 2);
        if (!in.read(reinterpret_cast<char *>(stereo.data()), n * 4)) throw std::runtime_error("Truncated recording");
        left -= n;
        // Keep the original large-v3-turbo input unchanged. Echo filtering is
        // for speaker attribution only and never touches the WAV or ASR mix.
        std::vector<float> mix(std::max<uint32_t>(n, WHISPER_SAMPLE_RATE + 1));
        for (uint32_t i = 0; i < n; ++i) mix[i] = (stereo[2*i] + stereo[2*i+1]) / 65536.f;
        auto activity = channelActivity(vad.get(), echo, stereo);
        if (std::all_of(mix.begin(), mix.end(), [](float v) { return v == 0; })) continue;
        if (whisper_full(ctx.get(), p, mix.data(), static_cast<int>(mix.size()))) throw std::runtime_error("Whisper transcription failed");
        const int count = whisper_full_n_segments(ctx.get());
        if (count) p.language = whisper_lang_str(whisper_full_lang_id(ctx.get()));
        auto sample = [&](int64_t cs) { return std::clamp<int64_t>(cs * (WHISPER_SAMPLE_RATE / 100), 0, n); };
        for (int i = 0; i < count; ++i) {
            std::string line = whisper_full_get_segment_text(ctx.get(), i);
            auto first = line.find_first_not_of(" \t\r\n");
            if (first == std::string::npos) continue;
            auto begin = sample(whisper_full_get_segment_t0(ctx.get(), i));
            auto end = sample(whisper_full_get_segment_t1(ctx.get(), i));
            turns.append({(start + begin) / double(WHISPER_SAMPLE_RATE), (start + end) / double(WHISPER_SAMPLE_RATE),
                          speaker(activity, begin, end), line.substr(first, line.find_last_not_of(" \t\r\n") - first + 1)});
        }
    }
    return turns.finish();
}
