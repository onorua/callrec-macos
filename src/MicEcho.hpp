#pragma once
#include <speex/speex_echo.h>
#include <speex/speex_preprocess.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <memory>
#include <stdexcept>
#include <vector>

// One adaptive filter per recording, not per chunk. Only modify the in-memory
// mic samples; the playback reference and the original stereo WAV stay intact.
class MicEcho {
    static constexpr int block = 160; // 10 ms at the CallRec WAV rate
    std::unique_ptr<SpeexEchoState, decltype(&speex_echo_state_destroy)> echo{
        speex_echo_state_init(block, 2048), speex_echo_state_destroy};
    std::unique_ptr<SpeexPreprocessState, decltype(&speex_preprocess_state_destroy)> post{
        speex_preprocess_state_init(block, 16000), speex_preprocess_state_destroy};
public:
    MicEcho() {
        if (!echo || !post) throw std::runtime_error("Could not initialize echo cancellation");
        int rate = 16000, noiseFloor = -6;
        speex_echo_ctl(echo.get(), SPEEX_ECHO_SET_SAMPLING_RATE, &rate);
        speex_preprocess_ctl(post.get(), SPEEX_PREPROCESS_SET_ECHO_STATE, echo.get());
        speex_preprocess_ctl(post.get(), SPEEX_PREPROCESS_SET_NOISE_SUPPRESS, &noiseFloor);
    }
    void clean(std::vector<int16_t> &stereo) {
        const size_t frames = stereo.size() / 2;
        for (size_t i = 0; i < frames; i += block) {
            std::array<int16_t, block> mic{}, remote{}, clean{};
            const size_t count = std::min<size_t>(block, frames - i);
            for (size_t j = 0; j < count; ++j) {
                mic[j] = stereo[2*(i+j)];
                remote[j] = stereo[2*(i+j)+1];
            }
            speex_echo_cancellation(echo.get(), mic.data(), remote.data(), clean.data());
            speex_preprocess_run(post.get(), clean.data());
            for (size_t j = 0; j < count; ++j) stereo[2*(i+j)] = clean[j];
        }
    }
};
