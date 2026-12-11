#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Capture.h"
#include "Detection.hpp"
#include "Speech.hpp"
#import "Models.hpp"
#include <sys/stat.h>
#include <map>

NSDictionary<NSString *, NSNumber *> *audioActivity(void);

static int status() {
    auto flags = audioActivity();
    if (!flags) { fprintf(stderr, "Cannot read Core Audio process activity\n"); return 1; }
    puts("INPUT  OUTPUT  BUNDLE ID");
    for (NSString *key in [flags.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        unsigned bits = flags[key].unsignedIntValue;
        printf("%-6s %-7s %s\n", bits & callrec::input ? "yes" : "no", bits & callrec::output ? "yes" : "no", key.UTF8String);
    }
    return 0;
}

static NSURL *folder() {
    return [NSFileManager.defaultManager.homeDirectoryForCurrentUser URLByAppendingPathComponent:@"Recordings/calls" isDirectory:YES];
}
static NSString *transcribe(NSURL *file, BOOL identify, bool *needsWhisper = nullptr) {
    if (needsWhisper) *needsWhisper = false;
    if (![file.pathExtension.lowercaseString isEqual:@"wav"]) return @"Expected a CallRec WAV recording";
    if ([file.lastPathComponent.lowercaseString hasSuffix:@".partial.wav"]) return @"Cannot transcribe an unfinished recording";
    NSURL *dir = modelFolder(WhisperSet);
    NSURL *model = [dir URLByAppendingPathComponent:@"ggml-large-v3-turbo-q8_0.bin"];
    NSURL *vad = [dir URLByAppendingPathComponent:@"ggml-silero-v5.1.2.bin"];
    if (modelState(WhisperSet) != ModelState::installed) {
        if (needsWhisper) *needsWhisper = true;
        return @"Install transcription models, then choose Transcribe recording…";
    }
    try {
        callrec::Voices voices;
        if (identify) { NSString *err = loadVoices(file, voices); if (err) return err; }
        auto text = transcript(model.fileSystemRepresentation, vad.fileSystemRepresentation, file.fileSystemRepresentation, identify ? &voices : nullptr);
        NSString *string = [NSString stringWithUTF8String:text.c_str()];
        NSURL *out = [[file URLByDeletingPathExtension] URLByAppendingPathExtension:@"txt"];
        NSError *error = nil;
        if (!string || ![string writeToURL:out atomically:YES encoding:NSUTF8StringEncoding error:&error])
            return error.localizedDescription ?: @"Cannot write transcript";
    } catch (const std::exception &e) { return @(e.what()); }
    return nil;
}

@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end
@implementation App {
    NSStatusItem *_item;
    NSMenuItem *_toggle, *_detail;
    NSMutableDictionary<NSString *, Capture *> *_sessions;
    NSMutableDictionary<NSString *, NSNumber *> *_retry;
    std::map<std::string, callrec::Grace> _grace;
    dispatch_queue_t _speech;
    NSSet<NSString *> *_active;
    NSUInteger _generation, _jobs;
    BOOL _enabled, _looking, _quitting;
    NSString *_installing;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _sessions = [NSMutableDictionary dictionary]; _retry = [NSMutableDictionary dictionary];
    _speech = dispatch_queue_create("callrec.whisper", DISPATCH_QUEUE_SERIAL);
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.imagePosition = NSImageOnly;
    _item.menu = [NSMenu new];
    _item.menu.delegate = self;
    _detail = [_item.menu addItemWithTitle:@"Monitoring off" action:nil keyEquivalent:@""];
    _toggle = [_item.menu addItemWithTitle:@"Enable monitoring" action:@selector(toggle:) keyEquivalent:@""];
    _toggle.target = self;
    for (NSString *set in @[WhisperSet, CommunitySet]) {
        NSMenuItem *entry = [_item.menu addItemWithTitle:set action:@selector(setup:) keyEquivalent:@""];
        entry.target = self; entry.representedObject = set;
    }
    NSMenuItem *voices = [_item.menu addItemWithTitle:@"Identify remote speakers (Community-1)" action:@selector(toggleVoices:) keyEquivalent:@""];
    voices.target = self; voices.state = [NSUserDefaults.standardUserDefaults boolForKey:@"community1"] ? NSControlStateValueOn : NSControlStateValueOff;
    [_item.menu addItemWithTitle:@"Transcribe recording…" action:@selector(retryRecording:) keyEquivalent:@""].target = self;
    [_item.menu addItemWithTitle:@"Open recordings" action:@selector(openFolder:) keyEquivalent:@""].target = self;
    [_item.menu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    [self refresh];
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"monitor"]) [self toggle:nil];
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *){ [self tick]; }];
}
- (void)refresh {
    NSString *symbol = @"mic", *state = _enabled ? @"Monitoring for calls" : @"Monitoring off";
    if (_sessions.count) { symbol = @"record.circle"; state = @"Recording"; }
    else if (_jobs) { symbol = @"text.bubble"; state = @"Transcribing"; }
    NSString *label = [@"CallRec: " stringByAppendingString:state];
    NSImage *icon = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    [icon setTemplate:YES];
    _item.button.image = icon;
    _item.button.toolTip = label;
    [_item.button setAccessibilityLabel:label];
    _toggle.title = _enabled ? @"Pause monitoring" : @"Enable monitoring";
}
- (void)message:(NSString *)text { _detail.title = text; NSLog(@"%@", text); }
- (BOOL)ensureFolder {
    NSError *err = nil;
    if ([NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:&err]) return YES;
    [self message:err.localizedDescription]; return NO;
}
- (void)openFolder:(id)sender { if ([self ensureFolder]) [NSWorkspace.sharedWorkspace openURL:folder()]; }
// Dock click (or relaunching the running app): there is no window to show.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible { [self openFolder:nil]; return NO; }
- (void)toggle:(id)sender {
    if (_enabled) {
        _enabled = NO; ++_generation;
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"monitor"];
        for (Capture *s in _sessions.allValues) [s stop];
        [self message:@"Monitoring paused"]; [self refresh]; return;
    }
    if (![self ensureFolder]) return;
    if (!CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess()) {
        [self message:@"Allow Screen & System Audio Recording in System Settings, then reopen CallRec"]; return;
    }
    NSUInteger generation = ++_generation;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation || self->_quitting) return;
            if (!granted) { [self message:@"Allow Microphone in System Settings, then enable monitoring"]; return; }
            self->_enabled = YES; [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"monitor"];
            [self message:@"Monitoring for calls"]; [self refresh]; [self tick];
        });
    }];
}
- (void)tick {
    if (!_enabled) return;
    auto flags = audioActivity();
    NSMutableSet *eligible = [NSMutableSet set];
    for (NSString *key in flags) if (callrec::duplex(flags[key].unsignedIntValue)) [eligible addObject:key];
    if (!flags) [self message:@"Cannot read Core Audio process activity"];
    NSArray *excluded = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"excludedBundleIDs"];
    if (excluded) [eligible minusSet:[NSSet setWithArray:excluded]];
    _active = eligible; // On detection failure, expire captures after the grace period.
    double now = NSProcessInfo.processInfo.systemUptime;
    for (NSString *key in _sessions) {
        if (_grace[key.UTF8String].expired([_active containsObject:key], now)) [_sessions[key] stop];
    }
    NSMutableSet *wanted = [_active mutableCopy];
    [wanted minusSet:[NSSet setWithArray:_sessions.allKeys]];
    for (NSString *key in _retry.allKeys) {
        if (_retry[key].doubleValue > now) [wanted removeObject:key];
        else [_retry removeObjectForKey:key];
    }
    if (_looking || !wanted.count) return;
    _looking = YES; NSUInteger gen = _generation;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *content, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_looking = NO;
            if (!self->_enabled || gen != self->_generation) return;
            if (!content.displays.count) { [self message:err.localizedDescription ?: @"No capture display"]; return; }
            for (NSString *key in wanted) {
                if ([self->_active containsObject:key] && !self->_sessions[key]) [self begin:key content:content];
            }
        });
    }];
}
- (void)begin:(NSString *)key content:(SCShareableContent *)content {
    NSMutableArray<SCRunningApplication *> *apps = [NSMutableArray array];
    for (SCRunningApplication *app in content.applications) if ([app.bundleIdentifier isEqual:key]) [apps addObject:app];
    if (!apps.count) return; // No system-wide fallback.
    NSString *label = apps.firstObject.applicationName ?: key;
    if (callrec::browser(key.lowercaseString.UTF8String)) {
        std::string match;
        for (SCWindow *w in content.windows) if ([w.owningApplication.bundleIdentifier isEqual:key]) {
            match = callrec::service(w.title.lowercaseString.UTF8String ?: ""); if (!match.empty()) break;
        }
        if (match.empty()) return;
        label = [label stringByAppendingFormat:@"-%s", match.c_str()];
    }
    NSDateFormatter *fmt = [NSDateFormatter new]; fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.dateFormat = @"yyyy-MM-dd_HH-mm-ss";
    NSString *safe = [[label componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@"-"];
    NSString *name = [NSString stringWithFormat:@"%@_%@_%@.wav", [fmt stringFromDate:NSDate.date], safe, [NSUUID.UUID.UUIDString substringToIndex:8]];
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:content.displays.firstObject includingApplications:apps exceptingWindows:@[]];
    Capture *session = [[Capture alloc] initWithFilter:filter file:[folder() URLByAppendingPathComponent:name] completion:^(NSURL *file, NSString *problem) {
        [self->_sessions removeObjectForKey:key]; self->_grace.erase(key.UTF8String);
        if (problem) {
            self->_retry[key] = @(NSProcessInfo.processInfo.systemUptime + 5);
            [self message:[NSString stringWithFormat:@"%@: %@", label, problem]];
        } else { [self enqueue:file manual:NO]; }
        [self refresh]; [self checkQuit];
    }];
    _sessions[key] = session; [session start]; [self message:[@"Recording: " stringByAppendingString:label]]; [self refresh];
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    for (NSMenuItem *entry in menu.itemArray) {
        if (entry.action != @selector(setup:)) continue;
        NSString *set = entry.representedObject;
        BOOL whisper = [set isEqual:WhisperSet];
        NSString *name = whisper ? @"Transcription models" : @"Community-1 models";
        ModelState state = modelState(set);
        NSString *status;
        if ([_installing isEqual:set]) status = @"Installing…";
        else if (state == ModelState::installed) status = @"Installed (Verify)";
        else if (state == ModelState::incomplete) status = @"Incomplete (Repair)";
        else status = whisper ? @"Not installed (Install 875 MB)" : @"Not installed (Install 11 MB)";
        entry.title = [NSString stringWithFormat:@"%@ — %@", name, status];
        entry.state = state == ModelState::installed ? NSControlStateValueOn : NSControlStateValueOff;
    }
}
- (void)setup:(NSMenuItem *)sender {
    [self install:sender.representedObject thenTranscribe:nil];
}
- (void)install:(NSString *)set thenTranscribe:(NSURL *)file {
    if (_installing) {
        NSString *msg = @"Model installation already in progress. Wait for it to finish, then retry.";
        [self message:msg];
        if (file) [self showProblem:msg file:file];
        return;
    }
    _installing = set;
    [self menuNeedsUpdate:_item.menu];
    [self message:[@"Downloading and verifying: " stringByAppendingString:set]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ @autoreleasepool {
        NSString *err = installModels(set, nil);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_installing = nil;
            [self menuNeedsUpdate:self->_item.menu];
            [self message:err ?: [@"Installed: " stringByAppendingString:set]];
            if (file && !err) [self enqueue:file manual:YES];
            if (file && err && !self->_quitting) [self showProblem:err file:file];
            [self checkQuit];
        });
    }});
}
- (void)toggleVoices:(NSMenuItem *)sender {
    BOOL enable = sender.state != NSControlStateValueOn;
    [NSUserDefaults.standardUserDefaults setBool:enable forKey:@"community1"];
    sender.state = enable ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)retryRecording:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel]; panel.directoryURL = folder();
    panel.allowedContentTypes = @[UTTypeWAV];
    if ([panel runModal] == NSModalResponseOK) [self enqueue:panel.URL manual:YES];
}
- (void)showProblem:(NSString *)problem file:(NSURL *)file {
    NSAlert *alert = [NSAlert new];
    alert.messageText = [@"Could not transcribe " stringByAppendingString:file.lastPathComponent];
    alert.informativeText = problem;
    [alert runModal];
}
- (void)offerWhisperFor:(NSURL *)file {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Install transcription models?";
    alert.informativeText = [NSString stringWithFormat:@"Download 875 MB, then transcribe %@ on this Mac. Your recording stays on disk.", file.lastPathComponent];
    [alert addButtonWithTitle:@"Install and Transcribe"];
    [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal] == NSAlertFirstButtonReturn) [self install:WhisperSet thenTranscribe:file];
}
- (void)enqueue:(NSURL *)file manual:(BOOL)manual {
    BOOL identify = [NSUserDefaults.standardUserDefaults boolForKey:@"community1"];
    ++_jobs; [self message:[@"Transcribing: " stringByAppendingString:file.lastPathComponent]];
    [self refresh];
    dispatch_async(_speech, ^{ @autoreleasepool {
        bool needsWhisper = false;
        NSString *err = transcribe(file, identify, &needsWhisper);
        dispatch_async(dispatch_get_main_queue(), ^{
            --self->_jobs;
            NSURL *out = [[file URLByDeletingPathExtension] URLByAppendingPathExtension:@"txt"];
            [self message:err ?: [@"Transcribed: " stringByAppendingString:out.lastPathComponent]];
            [self refresh];
            if (manual && !self->_quitting) {
                if (needsWhisper) [self offerWhisperFor:file];
                else if (err) [self showProblem:err file:file];
                else [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[out]];
            }
            [self checkQuit];
        });
    }});
}
- (void)checkQuit {
    if (_quitting && !_sessions.count && !_jobs && !_installing) [NSApp replyToApplicationShouldTerminate:YES];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    _enabled = NO; _quitting = YES; ++_generation;
    for (Capture *s in _sessions.allValues) [s stop];
    return (_sessions.count || _jobs || _installing) ? NSTerminateLater : NSTerminateNow;
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        umask(0077);
        if (argc == 2 && !strcmp(argv[1], "status")) return status();
        if ((argc == 3 || argc == 4) && !strcmp(argv[1], "install-models")) {
            NSString *set = !strcmp(argv[2], "whisper") ? WhisperSet : !strcmp(argv[2], "community-1") ? CommunitySet : nil;
            if (!set) { fputs("Expected whisper or community-1\n", stderr); return 2; }
            NSString *error = installModels(set, argc == 4 ? @(argv[3]) : nil);
            if (error) fprintf(stderr, "%s\n", error.UTF8String);
            return error ? 1 : 0;
        }
        if ((argc == 3 || (argc == 4 && !strcmp(argv[2], "--community-1"))) && !strcmp(argv[1], "transcribe")) {
            NSString *error = transcribe([NSURL fileURLWithPath:@(argv[argc-1])], argc == 4);
            if (error) fprintf(stderr, "%s\n", error.UTF8String);
            return error ? 1 : 0;
        }
        if (argc > 1 && strncmp(argv[1], "-psn_", 5) != 0) {
            fputs("Usage: CallRec [status | install-models {whisper|community-1} [SOURCE_DIR] | transcribe [--community-1] RECORDING.wav]\n", stderr); return 2;
        }
        [NSApplication sharedApplication];
        // A Dock app needs a main menu, otherwise Cmd-Q does nothing.
        NSMenu *bar = [NSMenu new], *appMenu = [NSMenu new];
        [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = appMenu;
        [appMenu addItemWithTitle:@"Quit CallRec" action:@selector(terminate:) keyEquivalent:@"q"];
        NSApp.mainMenu = bar;
        __attribute__((objc_precise_lifetime)) App *app = [App new]; NSApp.delegate = app;
        [NSApp run];
    }
}
