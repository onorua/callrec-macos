#pragma once
#include <algorithm>
#include <cstdio>
#include <string>

namespace callrec {
struct Segment {
    double start, end;
    int channel;
    std::string text;
};

// Feed chronological segments; retain an unfinished turn across audio chunks.
class TranscriptTurns {
    Segment turn{};
    std::string text;
    void flush() {
        if (turn.text.empty()) return;
        char prefix[64];
        std::snprintf(prefix, sizeof(prefix), "[%05.1f–%05.1f] %s: ", turn.start, turn.end, turn.channel == 0 ? "Me" : turn.channel == 1 ? "Remote" : "Unclear");
        text += prefix + turn.text + "\n";
    }
public:
    void append(const Segment &seg) {
        if (!turn.text.empty() && seg.channel != 2 && turn.channel == seg.channel && seg.start <= turn.end + 2) {
            turn.text += " " + seg.text;
            turn.end = std::max(turn.end, seg.end);
        } else {
            flush();
            turn = seg;
        }
    }
    std::string finish() { flush(); turn = {}; return text; }
};
}
