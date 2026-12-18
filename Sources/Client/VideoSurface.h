#pragma once
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>

// Shared rendering for windows, the desktop and the filtered login stream.
static inline AVSampleBufferDisplayLayer *MWAttachPlayer(NSView *surface, BOOL fit) {
    surface.wantsLayer = YES;
    AVSampleBufferDisplayLayer *player = [AVSampleBufferDisplayLayer layer];
    player.videoGravity = fit ? AVLayerVideoGravityResizeAspect : AVLayerVideoGravityResize;
    player.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    player.frame = surface.bounds;
    [surface.layer addSublayer:player];
    return player;
}
static inline BOOL MWPresentVideo(NSView *surface, AVSampleBufferDisplayLayer *player, CMSampleBufferRef sample) {
    player.frame = surface.bounds;
    if (player.status == AVQueuedSampleBufferRenderingStatusFailed)
        [player flush];
    [player enqueueSampleBuffer:sample];
    // Invalidate the backing view too, even when all AppKit controls are static.
    [surface setNeedsDisplayInRect:NSMakeRect(0, 0, 1, 1)];
    return player.status != AVQueuedSampleBufferRenderingStatusFailed;
}
