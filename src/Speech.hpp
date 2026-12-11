#pragma once
#include <string>
#include "Voices.hpp"
// Null voices: mixed ASR. Non-null: separate channels and label remote words.
std::string transcript(const char *modelPath, const char *vadPath, const char *wavPath, callrec::Voices *voices);
