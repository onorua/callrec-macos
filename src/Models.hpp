#pragma once
#import <Foundation/Foundation.h>
#include "Voices.hpp"

extern NSString *const WhisperSet;
extern NSString *const CommunitySet;
NSURL *modelFolder(NSString *set);
NSString *installModels(NSString *set, NSString *source);
NSString *loadVoices(NSURL *wav, callrec::Voices &voices);
