#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <libproc.h>
#include <vector>
#include "Detection.hpp"

static AudioObjectPropertyAddress address(AudioObjectPropertySelector s) {
    return {s, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}
template<class T> static bool property(AudioObjectID id, AudioObjectPropertySelector s, T &value) {
    auto a = address(s); UInt32 size = sizeof(value);
    return AudioObjectGetPropertyData(id, &a, 0, nullptr, &size, &value) == noErr;
}

// Attribute nested helpers (e.g. Chrome's audio service) to the outer app, not to
// whichever app is frontmost. Never combine unattributed input and output.
static NSString *bundleFor(AudioObjectID object) {
    pid_t pid = 0;
    if (!property(object, kAudioProcessPropertyPID, pid) || pid == getpid()) return nil;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof(path)) > 0) {
        NSString *exe = @(path);
        NSRange app = [exe rangeOfString:@".app/" options:NSCaseInsensitiveSearch];
        if (app.location != NSNotFound) {
            NSString *root = [exe substringToIndex:NSMaxRange(app) - 1];
            NSString *bundle = [NSBundle bundleWithPath:root].bundleIdentifier;
            if (bundle.length) return bundle;
        }
    }
    CFStringRef idRef = nullptr;
    if (!property(object, kAudioProcessPropertyBundleID, idRef)) return nil;
    return CFBridgingRelease(idRef);
}

NSDictionary<NSString *, NSNumber *> *audioActivity(void) {
    auto list = address(kAudioHardwarePropertyProcessObjectList);
    UInt32 bytes = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &list, 0, nullptr, &bytes)) return nil;
    std::vector<AudioObjectID> objects(bytes / sizeof(AudioObjectID));
    if (bytes && AudioObjectGetPropertyData(kAudioObjectSystemObject, &list, 0, nullptr, &bytes, objects.data())) return nil;
    NSMutableDictionary<NSString *, NSNumber *> *flags = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < bytes / sizeof(AudioObjectID); ++i) {
        UInt32 mic = 0, playback = 0;
        property(objects[i], kAudioProcessPropertyIsRunningInput, mic);
        property(objects[i], kAudioProcessPropertyIsRunningOutput, playback);
        if (!mic && !playback) continue;
        NSString *key = bundleFor(objects[i]);
        if (!key.length || [key isEqual:NSBundle.mainBundle.bundleIdentifier] ||
            [key.lowercaseString isEqual:@"org.audacityteam.audacity"]) continue;
        flags[key] = @(flags[key].unsignedIntValue | (mic ? callrec::input : 0) | (playback ? callrec::output : 0));
    }
    return flags;
}
