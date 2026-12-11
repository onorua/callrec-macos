#import "Models.hpp"
#include <cmath>

NSString *const WhisperSet = @"whisper-v1";
NSString *const CommunitySet = @"community-1-v1";

NSURL *modelFolder(NSString *set) {
    NSString *override = NSProcessInfo.processInfo.environment[@"CALLREC_MODEL_DIR"];
    NSURL *root = override.length ? [NSURL fileURLWithPath:override isDirectory:YES] :
        [[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject]
         URLByAppendingPathComponent:@"CallRec/Models" isDirectory:YES];
    return [root URLByAppendingPathComponent:set isDirectory:YES];
}

// The installer verifies hashes before publication. Menu checks only stat the
// manifest files, so opening the menu never hashes 875 MB or uses the network.
ModelState modelState(NSString *set) {
    NSURL *dir = modelFolder(set);
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:dir.path]) return ModelState::missing;
    NSURL *manifest = [NSBundle.mainBundle URLForResource:set withExtension:@"txt"];
    NSString *rows = manifest ? [NSString stringWithContentsOfURL:manifest encoding:NSUTF8StringEncoding error:nil] : nil;
    NSUInteger files = 0;
    for (NSString *row in [rows componentsSeparatedByString:@"\n"]) {
        if (!row.length || [row hasPrefix:@"https://"]) continue;
        NSArray *fields = [row componentsSeparatedByString:@" "];
        if (fields.count != 2) return ModelState::incomplete;
        NSURL *url = [dir URLByAppendingPathComponent:fields.lastObject];
        NSDictionary *attrs = [fm attributesOfItemAtPath:url.path error:nil];
        if (![attrs.fileType isEqual:NSFileTypeRegular] || !attrs.fileSize) return ModelState::incomplete;
        ++files;
    }
    return files ? ModelState::installed : ModelState::incomplete;
}

// The helper's stdout carries either the requested JSON or a failure message.
// Keep framework diagnostics on inherited stderr, outside the data stream.
static NSString *runHelper(NSArray<NSString *> *args, NSData **result) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/CallRecModels"];
    task.arguments = args;
    NSPipe *pipe = [NSPipe pipe]; task.standardOutput = pipe;
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) return err.localizedDescription;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile]; // drain before waiting
    [task waitUntilExit];
    if (task.terminationStatus) {
        NSString *message = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        return message.length ? message : @"Model helper failed; check the system log";
    }
    if (result) *result = data;
    return nil;
}

NSString *installModels(NSString *set, NSString *source) {
    NSURL *manifest = [NSBundle.mainBundle URLForResource:set withExtension:@"txt"];
    if (!manifest) return @"Missing model manifest";
    NSMutableArray *args = [@[@"install", manifest.path, modelFolder(set).path] mutableCopy];
    if (source) [args addObject:source];
    return runHelper(args, nullptr);
}

NSString *loadVoices(NSURL *wav, callrec::Voices &voices) {
    NSURL *dir = modelFolder(CommunitySet);
    if (modelState(CommunitySet) != ModelState::installed) return @"Install Community-1 models or turn off Identify remote speakers and retry";
    NSData *data = nil;
    NSString *err = runHelper(@[@"diarize", wav.path, dir.path], &data);
    if (err) return err;
    id rows = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![rows isKindOfClass:NSArray.class]) return @"Invalid Community-1 result";
    for (id row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || ![row[@"start"] isKindOfClass:NSNumber.class] ||
            ![row[@"end"] isKindOfClass:NSNumber.class] || ![row[@"speaker"] isKindOfClass:NSNumber.class]) return @"Invalid speaker turn";
        callrec::VoiceTurn t{[row[@"start"] doubleValue], [row[@"end"] doubleValue], [row[@"speaker"] intValue]};
        if (!std::isfinite(t.start) || !std::isfinite(t.end) || t.start < 0 || t.end < t.start || t.id < 0 ||
            (!voices.timeline.empty() && t.start < voices.timeline.back().end)) return @"Invalid exclusive speaker timeline";
        voices.timeline.push_back(t);
    }
    return nil;
}
