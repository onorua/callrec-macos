#import <ScreenCaptureKit/ScreenCaptureKit.h>

// Completion runs once on the main queue, after the file has been closed.
@interface Capture : NSObject <SCStreamOutput, SCStreamDelegate>
- (instancetype)initWithFilter:(SCContentFilter *)filter file:(NSURL *)url
                    completion:(void (^)(NSURL *saved, NSString *problem))completion;
- (void)start;
- (void)stop;
@end
