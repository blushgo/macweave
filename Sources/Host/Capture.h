#pragma once
#import "Wire.h"
#import "Platform.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
BOOL sendPacket(NSData *packet);
BOOL congested(void);
void notifyClient(NSDictionary *msg);
@interface VideoLane : NSObject
- (void)follow:(SCWindow *)w scale:(CGFloat)scale;
- (void)followDesktop:(SCContentFilter *)filter size:(CGSize)size;
- (void)stop;
- (void)keyframe;
- (NSDictionary *)stats;
@end
void sendPreview(SCWindow *w, uint32_t epoch);
void sendDesktopPreview(SCContentFilter *filter, CGSize size, uint32_t token);
