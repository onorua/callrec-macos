#pragma once
#import <Foundation/Foundation.h>
#include "Voices.hpp"

extern NSString *const WhisperSet;
extern NSString *const CommunitySet;
enum class ModelState { missing, incomplete, installed };
NSURL *modelFolder(NSString *set);
ModelState modelState(NSString *set);
NSString *installModels(NSString *set, NSString *source);
NSString *loadVoices(NSURL *wav, callrec::Voices &voices);
