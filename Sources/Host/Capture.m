#import "VideoSize.h"
#import "PreviewPolicy.h"
#import "AppAudio.h"
#import "Desktop.h"
#import "Capture.h"
#import <VideoToolbox/VideoToolbox.h>
#import <ImageIO/ImageIO.h>

@interface Stream : NSObject <SCStreamDelegate, SCStreamOutput> {
  @public
    atomic_int inflight;
    atomic_uint encoded, rejected;
    atomic_bool stale, needsKey;
    VTCompressionSessionRef encoder;
    int64_t lastPTS;
}
@property(strong) SCStream *sc;
@property(copy) NSString *audioToken;
@property pid_t audioOwner;
@property uint32_t wid, epoch;
@property int width, height;
@property double started;
@end
static void compressed(void *ref, void *cookie, OSStatus status, VTEncodeInfoFlags flags,
                       CMSampleBufferRef sample) {
    @autoreleasepool {
        Stream *owner = CFBridgingRelease(cookie);
        if (!owner)
            return;
        atomic_fetch_sub(&owner->inflight, 1);
        if (owner->stale || (owner.wid == MWDesktopID && isLocked()))
            return;
        if (status || !sample || (flags & kVTEncodeInfo_FrameDropped)) {
            owner->needsKey = YES;
            atomic_fetch_add(&owner->rejected, 1);
            return;
        }
        CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
        size_t n = block ? CMBlockBufferGetDataLength(block) : 0;
        if (!n || n > MWMaxBytes - 65536) {
            owner->needsKey = YES;
            return;
        }
        CMFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sample);
        NSArray *att = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, NO);
        MWHeader h = {.kind = MWVideo,
                      .wid = owner.wid,
                      .epoch = owner.epoch,
                      .keyframe =
                          ![att.firstObject[(__bridge NSString *)kCMSampleAttachmentKey_NotSync] boolValue]};
        NSMutableData *payload = [NSMutableData dataWithCapacity:n + 256];
        for (int i = 0; i < 3; i++) {
            size_t sz = 0;
            const uint8_t *p = NULL;
            if (CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, i, &p, &sz, NULL, NULL) != noErr || !p ||
                sz > 65535)
                return;
            h.config[i] = (uint32_t)sz;
            [payload appendBytes:p length:sz];
        }
        size_t offset = payload.length;
        [payload increaseLengthBy:n];
        if (CMBlockBufferCopyDataBytes(block, 0, n, (char *)payload.mutableBytes + offset))
            return;
        if (!owner->stale && sendPacket(pack(h, payload)))
            atomic_fetch_add(&owner->encoded, 1);
        else
            owner->needsKey = YES;
    }
}
@implementation Stream
- (BOOL)open:(SCContentFilter *)filter queue:(dispatch_queue_t)queue {
    NSDictionary *spec =
        @{(__bridge NSString *)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder : @YES};
    OSStatus r = VTCompressionSessionCreate(NULL, _width, _height, kCMVideoCodecType_HEVC,
                                            (__bridge CFDictionaryRef)spec, NULL, NULL, compressed, NULL, &encoder);
    if (r || !encoder)
        return NO;
#define PROP(k, v) VTSessionSetProperty(encoder, k, (__bridge CFTypeRef)(v))
    PROP(kVTCompressionPropertyKey_ProfileLevel, (__bridge NSString *)kVTProfileLevel_HEVC_Main_AutoLevel);
    PROP(kVTCompressionPropertyKey_RealTime, @YES);
    PROP(kVTCompressionPropertyKey_AllowFrameReordering, @NO);
    PROP(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, @YES);
    PROP(kVTCompressionPropertyKey_ExpectedFrameRate, @60);
    PROP(kVTCompressionPropertyKey_MaxKeyFrameInterval, @60);
    PROP(kVTCompressionPropertyKey_MaxFrameDelayCount, @3);
    PROP(kVTCompressionPropertyKey_AverageBitRate, @(MAX(8000000, MIN(48000000, 3 * _width * _height))));
#undef PROP
    if (VTCompressionSessionPrepareToEncodeFrames(encoder))
        return NO;
    needsKey = YES;
    _started = now();
    SCStreamConfiguration *c = [SCStreamConfiguration new];
    c.width = _width;
    c.height = _height;
    c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    c.showsCursor = NO;
    c.queueDepth = 4;
    c.capturesAudio = _audioToken != nil;
    if (c.capturesAudio) {
        c.sampleRate = MWAudioRate;
        c.channelCount = 2;
        c.excludesCurrentProcessAudio = YES;
    }
    c.shouldBeOpaque = YES;
    c.minimumFrameInterval = CMTimeMake(1, 60);
    c.scalesToFit = YES;
    c.captureResolution = SCCaptureResolutionBest;
    c.ignoreShadowsSingleWindow = YES;
    c.includeChildWindows = NO;
    _sc = [[SCStream alloc] initWithFilter:filter configuration:c delegate:self];
    NSError *e = nil;
    if (![_sc addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:&e])
        return NO;
    if (_audioToken && ![_sc addStreamOutput:self type:SCStreamOutputTypeAudio sampleHandlerQueue:queue error:&e])
        return NO;
    [_sc startCaptureWithCompletionHandler:^(NSError *err) {
        if (err)
            self->stale = YES;
    }];
    return YES;
}
- (void)stream:(SCStream *)s didStopWithError:(NSError *)error {
    stale = YES;
}
- (void)sendAudio:(CMSampleBufferRef)sample {
    if (!_audioToken || _wid == MWDesktopID || stale || congested() || isLocked() ||
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != _audioOwner)
        return;
    CMItemCount count = CMSampleBufferGetNumSamples(sample);
    CMFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sample);
    if (!desc || CMFormatDescriptionGetMediaType(desc) != kCMMediaType_Audio ||
        count < 1 || count > MWAudioMaxFrames || !CMSampleBufferDataIsReady(sample))
        return;
    const AudioStreamBasicDescription *fmt = CMAudioFormatDescriptionGetStreamBasicDescription(desc);
    if (!fmt || fmt->mFormatID != kAudioFormatLinearPCM || !(fmt->mFormatFlags & kAudioFormatFlagIsFloat) ||
        fmt->mBitsPerChannel != 32 || fmt->mSampleRate != MWAudioRate || fmt->mChannelsPerFrame != 2)
        return;
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithStreamDescription:fmt];
    if (!format)
        return;
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:(unsigned)count];
    buf.frameLength = (unsigned)count;
    if (!buf || CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, 0, (int)count, buf.mutableAudioBufferList))
        return;
    NSData *pcm = MWPCM16(buf);
    if (pcm && !stale)
        notifyClient(@{@"event" : @"appAudio", @"id" : @(_wid), @"token" : _audioToken,
                       @"pcm" : [pcm base64EncodedStringWithOptions:0]});
}
- (void)stream:(SCStream *)s didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    @autoreleasepool {
        if (type == SCStreamOutputTypeAudio && s == _sc) {
            [self sendAudio:sample];
            return;
        }
        if (type != SCStreamOutputTypeScreen || stale || !encoder || s != _sc || (_wid == MWDesktopID && isLocked()))
            return;
        NSArray *meta = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, NO);
        if (!meta.count || [meta.firstObject[SCStreamFrameInfoStatus] integerValue] != SCFrameStatusComplete)
            return;
        CVPixelBufferRef p = CMSampleBufferGetImageBuffer(sample);
        if (!p || CVPixelBufferGetWidth(p) != _width || CVPixelBufferGetHeight(p) != _height)
            return;
        if (inflight >= 5 || congested()) {
            atomic_fetch_add(&rejected, 1);
            return;
        }
        int64_t pts = MAX((int64_t)(now() * 1000000), lastPTS + 1);
        lastPTS = pts;
        NSDictionary *attrs = atomic_exchange(&needsKey, false)
                                  ? @{(__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame : @YES}
                                  : nil;
        atomic_fetch_add(&inflight, 1);
        void *ctx = (__bridge_retained void *)self;
        OSStatus rc = VTCompressionSessionEncodeFrame(encoder, p, CMTimeMake(pts, 1000000), kCMTimeInvalid,
                                                      (__bridge CFDictionaryRef)attrs, ctx, NULL);
        if (rc) {
            CFBridgingRelease(ctx);
            atomic_fetch_sub(&inflight, 1);
            needsKey = YES;
            atomic_fetch_add(&rejected, 1);
        }
    }
}
- (void)shutdown:(dispatch_queue_t)queue {
    stale = YES;
    SCStream *s = _sc;
    if (s)
        [s stopCaptureWithCompletionHandler:^(NSError *e){
        }];
    dispatch_async(queue, ^{
        if (self->encoder) {
            VTCompressionSessionCompleteFrames(self->encoder, kCMTimeInvalid);
            VTCompressionSessionInvalidate(self->encoder);
            CFRelease(self->encoder);
            self->encoder = NULL;
        }
        self.sc = nil;
    });
}
@end
@implementation VideoLane {
    dispatch_queue_t _queue;
    Stream *_current;
    double _retry;
    uint32_t _epoch;
}
- (instancetype)init {
    if ((self = [super init]))
        _queue = dispatch_queue_create(
            "macweave.encoder",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    return self;
}
- (void)stop {
    [_current shutdown:_queue];
    _current = nil;
}
- (void)keyframe {
    if (_current)
        _current->needsKey = YES;
}
- (void)follow:(SCWindow *)w scale:(CGFloat)scale {
    if (!w) {
        [self stop];
        return;
    }
    [self followID:w.windowID size:MWCaptureSize(w.frame.size, scale) window:w filter:nil];
}
- (void)followDesktop:(SCContentFilter *)filter size:(CGSize)size {
    [self followID:MWDesktopID size:size window:nil filter:filter];
}
- (void)followID:(uint32_t)num size:(CGSize)size window:(SCWindow *)w filter:(SCContentFilter *)filter {
    int width = (int)size.width, height = (int)size.height;
    if (!MWValidVideoSize(width, height))
        return;
    if (_current && _current.wid == num && _current.width == width && _current.height == height &&
        !_current->stale && (_current->encoded || now() - _current.started < 3.5))
        return;
    if (now() < _retry)
        return;
    [self stop];
    Stream *v = [Stream new];
    v.width = width;
    v.height = height;
    v.wid = num;
    if (w && num != MWDesktopID) {
        v.audioToken = _audioToken;
        v.audioOwner = w.owningApplication.processID;
    }
    v.epoch = ++_epoch;
    if (!filter)
        filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:w];
    if (![v open:filter queue:_queue]) {
        [v shutdown:_queue];
        _retry = now() + 2;
        notifyClient(@{@"event" : @"fallback", @"id" : @(num)});
        return;
    }
    _current = v;
    _retry = now() + .18;
}
- (NSDictionary *)stats {
    Stream *v = _current;
    if (!v)
        return @{};
    return @{
        @"id" : @(v.wid),
        @"epoch" : @(v.epoch),
        @"width" : @(v.width),
        @"height" : @(v.height),
        @"encoded" : @(atomic_load(&v->encoded)),
        @"dropped" : @(atomic_load(&v->rejected))
    };
}
@end
static atomic_int screenshots;
static BOOL preview(SCContentFilter *f, uint32_t num, CGSize size, uint32_t epoch) {
    if (screenshots >= 2 || congested() || isLocked())
        return NO;
    SCStreamConfiguration *cfg = [SCStreamConfiguration new];
    cfg.width = size.width;
    cfg.height = size.height;
    cfg.showsCursor = NO;
    cfg.ignoreShadowsSingleWindow = YES;
    cfg.includeChildWindows = NO;
    atomic_fetch_add(&screenshots, 1);
    [SCScreenshotManager
        captureImageWithFilter:f
                 configuration:cfg
             completionHandler:^(CGImageRef im, NSError *e) {
                 @autoreleasepool {
                     if (im && !e && !isLocked() && !congested()) {
                         NSMutableData *data = [NSMutableData new];
                         CGImageDestinationRef dest = CGImageDestinationCreateWithData(
                             (__bridge CFMutableDataRef)data, CFSTR("public.jpeg"), 1, NULL);
                         if (dest) {
                             CGImageDestinationAddImage(
                                 dest, im,
                                 (__bridge CFDictionaryRef)
                                     @{(__bridge id)kCGImageDestinationLossyCompressionQuality : @.90});
                             if (CGImageDestinationFinalize(dest))
                                 sendPacket(pack((MWHeader){.kind = MWPreview, .wid = num, .epoch = epoch}, data));
                             CFRelease(dest);
                         }
                     }
                     atomic_fetch_sub(&screenshots, 1);
                 }
             }];
    return YES;
}
BOOL sendPreview(SCWindow *w, uint32_t epoch, BOOL highResolution) {
    return preview([[SCContentFilter alloc] initWithDesktopIndependentWindow:w], w.windowID,
                   MWPreviewSize(w.frame.size, highResolution), epoch);
}
void sendDesktopPreview(SCContentFilter *filter, CGSize size, uint32_t token) {
    preview(filter, MWDesktopID, size, token);
}
