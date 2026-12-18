#pragma once
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <assert.h>

// Synthetic pixels only. No capture, account data or real login process.
static CMSampleBufferRef createTestLoginSample(size_t width, size_t height) CF_RETURNS_RETAINED;
static CMSampleBufferRef createTestLoginSample(size_t width, size_t height) {
    CVPixelBufferRef pixels = NULL;
    assert(!CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, NULL, &pixels));
    assert(!CVPixelBufferLockBaseAddress(pixels, 0));
    memset(CVPixelBufferGetBaseAddress(pixels), 255, CVPixelBufferGetBytesPerRow(pixels) * height);
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    CMVideoFormatDescriptionRef format = NULL;
    assert(!CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixels, &format));
    CMSampleTimingInfo timing = {kCMTimeInvalid, kCMTimeZero, kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    assert(!CMSampleBufferCreateReadyWithImageBuffer(NULL, pixels, format, &timing, &sample));
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0),
                         kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    CFRelease(format);
    CFRelease(pixels);
    return sample;
}
