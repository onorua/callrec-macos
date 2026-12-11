#pragma once
#include "TranscriptTurns.hpp"
#include <vector>

namespace callrec {
// Ignore ASCII case/punctuation; preserve UTF-8 rather than splitting multibyte words.
inline std::vector<std::string> echoWords(const std::string &text) {
    std::vector<std::string> words;
    std::string word;
    for (unsigned char c : text) {
        if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
        if (c >= 128 || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) word += char(c);
        else if (!word.empty()) { words.push_back(word); word.clear(); }
    }
    if (!word.empty()) words.push_back(word);
    return words;
}

// Adaptive cancellation can leave intelligible mic bleed as it converges. Like
// CallScribe, compare mic text only to playback decoded in the same time window.
inline bool repeatsPlayback(const Segment &mic, const std::vector<Segment> &chunk) {
    if (mic.channel != 0) return false;
    auto words = echoWords(mic.text);
    if (words.size() < 2) return false; // keep short backchannels rather than guessing
    // Longest common subsequence counts in-order matches without reusing words.
    std::vector<size_t> matches(words.size() + 1);
    for (const auto &seg : chunk) {
        if (seg.start > mic.end + 1.5) break; // chunk is chronological
        if (seg.channel != 1 || seg.end < mic.start - 1.5) continue;
        for (const auto &remote : echoWords(seg.text)) {
            size_t previous = 0;
            for (size_t i = 1; i <= words.size(); ++i) {
                size_t old = matches[i];
                matches[i] = words[i-1] == remote ? previous + 1 : std::max(old, matches[i-1]);
                previous = old;
            }
        }
    }
    return matches.back() * 10 >= words.size() * 7;
}
}
