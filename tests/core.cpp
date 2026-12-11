#include "Detection.hpp"
#include "Wave.hpp"
#include "TranscriptTurns.hpp"
#include "Voices.hpp"
#include "EchoWords.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <unistd.h>
#define REQUIRE(x) do { if (!(x)) throw std::runtime_error(#x); } while (0)

int main() {
    using namespace callrec;
    REQUIRE(!duplex(input) && !duplex(output) && duplex(input | output));
    REQUIRE(browser("com.google.chrome.beta") && browser("com.apple.safari"));
    REQUIRE(!browser("com.google.chromeother") && !browser("org.signal.signal"));
    REQUIRE(service("music").empty() && service("jitsi meeting").size() && service("zoom call") == "zoom");
    Grace g;
    REQUIRE(!g.expired(false, 0) && !g.expired(true, 4) && !g.expired(false, 5));
    REQUIRE(!g.expired(false, 9.9) && g.expired(false, 10));

    TranscriptTurns turns;
    turns.append({115, 120, 1, "First."});
    turns.append({120, 125, 1, "Still speaking."}); // across a chunk boundary
    turns.append({124, 126, 0, "Interruption."});
    turns.append({125, 128, 1, "Reply."});
    turns.append({131, 132, 1, "After a pause."});
    REQUIRE(turns.finish() == "[115.0–125.0] Remote: First. Still speaking.\n"
                              "[124.0–126.0] Me: Interruption.\n"
                              "[125.0–128.0] Remote: Reply.\n"
                              "[131.0–132.0] Remote: After a pause.\n");

    Voices voices{{{1, 2, 8}, {2, 4, 3}, {121, 122, 8}}, {}};
    REQUIRE(voices.label(0, 1) == 0 && voices.label(1, 2) == 1);
    REQUIRE(voices.label(1.9, 2.4) == 2); // choose greatest overlap, not first turn
    REQUIRE(voices.label(5, 6) == 0 && voices.label(121, 122) == 1);
    TranscriptTurns grouped;
    grouped.append({1, 2, 1, "One", 1}); grouped.append({2, 3, 1, "Two", 2});
    grouped.append({3, 4, 1, "Unknown"});
    REQUIRE(grouped.finish() == "[001.0–002.0] Remote 1: One\n[002.0–003.0] Remote 2: Two\n[003.0–004.0] Remote: Unknown\n");

    std::vector<Segment> playback{{1, 2, 1, "And so,"}, {2, 3, 1, "my fellow."}};
    REQUIRE(repeatsPlayback({1, 3, 0, "and so my fellow…"}, playback));
    REQUIRE(!repeatsPlayback({1, 3, 0, "my actual reply"}, playback));
    REQUIRE(!repeatsPlayback({1, 3, 0, "so"}, playback));
    REQUIRE(!repeatsPlayback({10, 12, 0, "and so"}, playback));

    char dir[] = "/tmp/callrec-test-XXXXXX";
    REQUIRE(mkdtemp(dir));
    auto file = std::filesystem::path(dir) / "sample.wav";
    int16_t local[] = {8,9,10}, remote[] = {11,12};
    {
        Wave w(file.c_str());
        w.append(1, 2, remote, 2); w.append(0, -1, local, 3); w.append(0, 2, local, 1); w.finish();
    }
    std::ifstream in(file, std::ios::binary);
    in.seekg(40); uint32_t bytes = 0; in.read((char *)&bytes, 4); REQUIRE(bytes == 16);
    std::array<int16_t,8> data{}, expected{9,0,10,0,8,11,0,12};
    REQUIRE(in.read((char *)data.data(), bytes) && data == expected);
    bool collision = false;
    try { Wave w(file.c_str()); } catch (const std::runtime_error &) { collision = true; }
    REQUIRE(collision);
    bool partial = false;
    try { Wave w((std::filesystem::path(dir)/"partial.wav").c_str()); w.append(0,0,local,3); w.finish(); }
    catch (const std::runtime_error &) { partial = true; }
    REQUIRE(partial); std::filesystem::remove_all(dir);
    std::cout << "Detection, grace, stereo placement, and partial-file checks passed\n";
}
