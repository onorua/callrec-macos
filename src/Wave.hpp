#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <stdexcept>
#include <vector>

// A seekable stereo PCM file. Both capture callbacks use the same serial queue.
// Writing by presentation time preserves silence and tolerates callback reordering.
class Wave {
    using Frame = std::array<int16_t, 2>;
    FILE *file;
    uint32_t frames = 0;
    bool seen[2] = {};

    void seek(int64_t offset) {
        if (fseeko(file, offset, SEEK_SET)) throw std::runtime_error("WAV seek failed");
    }
    void put(const void *data, size_t bytes) {
        if (fwrite(data, 1, bytes, file) != bytes) throw std::runtime_error("WAV write failed");
    }
    void word(uint32_t n, int bytes) {
        for (int i = 0; i < bytes; ++i, n >>= 8) { uint8_t b = n; put(&b, 1); }
    }
    void header() {
        seek(0); put("RIFF", 4); word(36 + 4 * frames, 4); put("WAVEfmt ", 8);
        word(16, 4); word(1, 2); word(2, 2); word(rate, 4); word(4 * rate, 4);
        word(4, 2); word(16, 2); put("data", 4); word(4 * frames, 4);
    }
public:
    static constexpr uint32_t rate = 16000;
    explicit Wave(const char *path) : file(fopen(path, "wb+x")) {
        if (!file) throw std::runtime_error("Cannot create recording");
        try { header(); } catch (...) { fclose(file); throw; }
    }
    Wave(const Wave &) = delete;
    ~Wave() { if (file) fclose(file); }
    void append(unsigned side, int64_t start, const int16_t *pcm, size_t count) {
        if (side > 1) throw std::runtime_error("Invalid channel");
        if (start < 0) {
            if (start <= -static_cast<int64_t>(count)) return;
            pcm -= start; count -= static_cast<size_t>(-start); start = 0;
        }
        if (!count) return;
        constexpr uint32_t limit = (UINT32_MAX - 36) / 4;
        if (start > limit || count > limit - start) throw std::runtime_error("WAV size limit exceeded");
        std::vector<Frame> buf(count, Frame{});
        int64_t offset = 44 + 4 * start;
        if (start < frames) {
            size_t overlap = std::min<size_t>(frames - start, count);
            seek(offset);
            if (fread(buf.data(), sizeof(Frame), overlap, file) != overlap) throw std::runtime_error("WAV read failed");
        }
        for (size_t i = 0; i < count; ++i) buf[i][side] = pcm[i];
        seek(offset); put(buf.data(), count * sizeof(Frame)); // macOS CPUs are little-endian
        if (start + count > frames) { frames = static_cast<uint32_t>(start + count); header(); }
        seen[side] = true;
    }
    bool hasSamples() const { return seen[0] || seen[1]; }
    void finish() {
        int result = fclose(file); file = nullptr;
        if (result) throw std::runtime_error("WAV close failed");
        if (!seen[0] || !seen[1]) throw std::runtime_error("Missing microphone or application audio");
    }
};
