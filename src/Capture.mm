#import "Capture.h"
#import <AVFoundation/AVFoundation.h>
#include "Wave.hpp"
#include <memory>

@implementation Capture {
    SCStream *_stream;
    dispatch_queue_t _queue;
    AVAudioConverter *_convert[2];
    AVAudioFormat *_mono;
    CMTime _origin;
    std::unique_ptr<Wave> _wave;
    NSURL *_url, *_partial;
    void (^_completion)(NSURL *, NSString *);
    NSString *_problem;
    BOOL _started, _stopRequested, _done;
}
- (instancetype)initWithFilter:(SCContentFilter *)filter file:(NSURL *)url
                    completion:(void (^)(NSURL *, NSString *))completion {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("callrec.audio", DISPATCH_QUEUE_SERIAL);
        _url = url;
        _partial = [[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"partial.wav"];
        _completion = [completion copy]; _origin = kCMTimeInvalid;
        _mono = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:Wave::rate channels:1 interleaved:NO];
        SCStreamConfiguration *config = [SCStreamConfiguration new];
        config.capturesAudio = YES; config.captureMicrophone = YES;
        config.excludesCurrentProcessAudio = YES;
        config.sampleRate = 48000; config.channelCount = 1;
        config.width = 2; config.height = 2; config.minimumFrameInterval = CMTimeMake(1, 1);
        _stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:self];
    }
    return self;
}
- (void)start {
    dispatch_async(_queue, ^{
        NSError *err = nil;
        if (![self->_stream addStreamOutput:self type:SCStreamOutputTypeAudio sampleHandlerQueue:self->_queue error:&err] ||
            ![self->_stream addStreamOutput:self type:SCStreamOutputTypeMicrophone sampleHandlerQueue:self->_queue error:&err]) {
            [self finish:err.localizedDescription ?: @"Cannot attach audio outputs"]; return;
        }
        try { self->_wave = std::make_unique<Wave>(self->_partial.fileSystemRepresentation); }
        catch (const std::exception &e) { [self finish:@(e.what())]; return; }
        [self->_stream startCaptureWithCompletionHandler:^(NSError *error) {
            dispatch_async(self->_queue, ^{
                if (self->_done) return;
                if (error) { [self finish:error.localizedDescription]; return; }
                self->_started = YES;
                if (self->_stopRequested) [self requestStop];
            });
        }];
    });
}
- (void)stop { dispatch_async(_queue, ^{ [self requestStop]; }); }
- (void)requestStop {
    _stopRequested = YES;
    if (!_started || _done) return;
    _started = NO;
    [_stream stopCaptureWithCompletionHandler:^(NSError *err) {
        dispatch_async(self->_queue, ^{ [self finish:err.localizedDescription]; });
    }];
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(_queue, ^{ [self finish:error.localizedDescription ?: @"Stream interrupted"]; });
}
- (void)finish:(NSString *)reason {
    if (_done) return;
    _done = YES; _stream = nil;
    NSString *failure = _problem ?: reason;
    if (!failure) {
        try { _wave->finish(); }
        catch (const std::exception &e) { failure = @(e.what()); }
    }
    BOOL empty = _wave && !_wave->hasSamples();
    _wave.reset();
    if (failure && empty) [NSFileManager.defaultManager removeItemAtURL:_partial error:nullptr];
    if (!failure) {
        NSError *err = nil;
        if (![NSFileManager.defaultManager moveItemAtURL:_partial toURL:_url error:&err]) failure = err.localizedDescription;
    }
    dispatch_async(dispatch_get_main_queue(), ^{ self->_completion(failure ? nil : self->_url, failure); });
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (_done || _problem || !CMSampleBufferDataIsReady(sample) || CMSampleBufferGetNumSamples(sample) <= 0) return;
    @autoreleasepool {
        try { [self writeSample:sample side:type == SCStreamOutputTypeMicrophone ? 0 : 1]; }
        catch (const std::exception &e) { _problem = @(e.what()); [self requestStop]; }
    }
}
- (void)writeSample:(CMSampleBufferRef)sample side:(unsigned)side {
    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!CMTIME_IS_NUMERIC(pts)) throw std::runtime_error("Missing audio timestamp");
    if (!CMTIME_IS_VALID(_origin)) _origin = pts;
    AVAudioFormat *fmt = [[AVAudioFormat alloc] initWithCMAudioFormatDescription:CMSampleBufferGetFormatDescription(sample)];
    if (!fmt || fmt.sampleRate <= 0) throw std::runtime_error("Invalid capture format");
    if (![_convert[side].inputFormat isEqual:fmt]) {
        _convert[side] = [[AVAudioConverter alloc] initFromFormat:fmt toFormat:_mono];
        if (!_convert[side]) throw std::runtime_error("Unsupported capture format");
        _convert[side].primeMethod = AVAudioConverterPrimeMethod_None;
        _convert[side].downmix = YES;
    }
    AVAudioFrameCount n = (AVAudioFrameCount)CMSampleBufferGetNumSamples(sample);
    AVAudioPCMBuffer *in = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:n];
    in.frameLength = n;
    if (!in || CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, 0, n, in.mutableAudioBufferList))
        throw std::runtime_error("Cannot read capture buffer");
    AVAudioFrameCount capacity = (AVAudioFrameCount)ceil(n * (Wave::rate / fmt.sampleRate)) + 64;
    AVAudioPCMBuffer *out = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_mono frameCapacity:capacity];
    __block BOOL supplied = NO;
    NSError *err = nil;
    auto status = [_convert[side] convertToBuffer:out error:&err withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount, AVAudioConverterInputStatus *state) {
        *state = supplied ? AVAudioConverterInputStatus_NoDataNow : AVAudioConverterInputStatus_HaveData;
        if (supplied) return nil;
        supplied = YES; return in;
    }];
    if (status == AVAudioConverterOutputStatus_Error) throw std::runtime_error(err.localizedDescription.UTF8String ?: "Audio conversion failed");
    auto offset = CMTimeConvertScale(CMTimeSubtract(pts, _origin), Wave::rate, kCMTimeRoundingMethod_RoundHalfAwayFromZero);
    _wave->append(side, offset.value, out.int16ChannelData[0], out.frameLength);
}
@end
