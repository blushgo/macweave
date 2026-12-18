#import "VideoSize.h"
#import "Decoder.h"
#import "Platform.h"
#import <VideoToolbox/VideoToolbox.h>
// Single hardware decoder. Discard packets from the previous window after a transition.
@implementation Decoder {
    VTDecompressionSessionRef decoder;
    CMVideoFormatDescriptionRef fmt;
    unsigned epoch, target, kind;
}
- (void)reset {
    if (decoder) {
        VTDecompressionSessionWaitForAsynchronousFrames(decoder);
        VTDecompressionSessionInvalidate(decoder);
        CFRelease(decoder);
        decoder = NULL;
    }
    if (fmt) {
        CFRelease(fmt);
        fmt = NULL;
    }
}
- (void)dealloc {
    [self reset];
}
- (BOOL)decode:(NSData *)data header:(MWHeader)h {
    const uint8_t *bytes = data.bytes;
    size_t sizes[] = {h.config[0], h.config[1], h.config[2]};
    size_t n = sizes[0] + sizes[1] + sizes[2];
    if (h.kind == kind && h.epoch < epoch)
        return YES;
    if (h.kind != kind || h.epoch != epoch || target != h.wid || !decoder) {
        if (!h.keyframe)
            return NO;
        [self reset];
        const uint8_t *sets[] = {bytes, bytes + sizes[0], bytes + sizes[0] + sizes[1]};
        if (CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL, 3, sets, sizes, 4, NULL, &fmt) || !fmt)
            return NO;
        CMVideoDimensions dim = CMVideoFormatDescriptionGetDimensions(fmt);
        if (!MWValidVideoSize(dim.width, dim.height) ||
            (h.kind == MWLoginVideo && (dim.width > MWLoginWidth || dim.height > MWLoginHeight)))
            return NO;
        NSDictionary *hardware =
            @{(__bridge NSString *)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder : @YES};
        NSDictionary *attrs = @{
            (__bridge NSString *)
            kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}
        };
        if (VTDecompressionSessionCreate(NULL, fmt, (__bridge CFDictionaryRef)hardware,
                                         (__bridge CFDictionaryRef)attrs, NULL, &decoder) ||
            !decoder)
            return NO;
        VTSessionSetProperty(decoder, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
        kind = h.kind;
        epoch = h.epoch;
        target = h.wid;
    }
    size_t sz = data.length - n;
    CMBlockBufferRef block = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(NULL, NULL, sz, kCFAllocatorDefault, NULL, 0, sz, 0, &block))
        return NO;
    if (CMBlockBufferReplaceDataBytes(bytes + n, block, 0, sz)) {
        CFRelease(block);
        return NO;
    }
    CMSampleTimingInfo ts = {kCMTimeInvalid, CMTimeMakeWithSeconds(now(), 1000000), kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    OSStatus rc = CMSampleBufferCreateReady(NULL, block, fmt, 1, 1, &ts, 1, &sz, &sample);
    CFRelease(block);
    if (rc || !sample)
        return NO;
    void (^output)(MWHeader, CMSampleBufferRef) = [_deliver copy];
    rc = VTDecompressionSessionDecodeFrameWithOutputHandler(
        decoder, sample, kVTDecodeFrame_EnableAsynchronousDecompression, NULL,
        ^(OSStatus result, VTDecodeInfoFlags info, CVImageBufferRef p, CMTime time, CMTime duration) {
            @autoreleasepool {
                if (result || !p) {
                    output(h, NULL);
                    return;
                }
                CMVideoFormatDescriptionRef format = NULL;
                CMSampleBufferRef ready = NULL;
                if (CMVideoFormatDescriptionCreateForImageBuffer(NULL, p, &format) || !format)
                    return;
                CMSampleTimingInfo timestamp = {kCMTimeInvalid, time, kCMTimeInvalid};
                OSStatus err = CMSampleBufferCreateReadyWithImageBuffer(NULL, p, format, &timestamp, &ready);
                CFRelease(format);
                if (err || !ready)
                    return;
                CFArrayRef arr = CMSampleBufferGetSampleAttachmentsArray(ready, YES);
                if (arr)
                    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(arr, 0),
                                         kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
                output(h, ready);
                CFRelease(ready);
            }
        });
    CFRelease(sample);
    return rc == 0;
}
@end
