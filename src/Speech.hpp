#pragma once
#include <string>
// Transcribe the original mix once, then attribute and group speaker turns. Throws on failure.
std::string transcript(const char *modelPath, const char *vadPath, const char *wavPath);
