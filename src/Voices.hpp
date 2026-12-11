#pragma once
#include <algorithm>
#include <map>
#include <vector>

namespace callrec {
struct VoiceTurn { double start, end; int id; };
// One sorted, exclusive timeline for the entire right track. Return zero for
// words with no overlapping voice; numbers are assigned on first matched word.
struct Voices {
    std::vector<VoiceTurn> timeline;
    std::map<int, int> labels;
    int label(double start, double end) {
        auto it = std::partition_point(timeline.begin(), timeline.end(),
                                       [start](const VoiceTurn &t) { return t.end <= start; });
        double best = 0;
        int id = -1;
        for (; it != timeline.end() && it->start < end; ++it) {
            auto overlap = std::min(it->end, end) - std::max(it->start, start);
            if (overlap > best) { best = overlap; id = it->id; }
        }
        if (id < 0) return 0;
        return labels.emplace(id, static_cast<int>(labels.size()) + 1).first->second;
    }
};
}
