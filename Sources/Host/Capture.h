#pragma once
#import "Wire.h"
#import "Platform.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
BOOL sendPacket(NSData *packet);
BOOL congested(void);
void notifyClient(NSDictionary *msg);
@interface VideoLane : NSObject
- (void)follow:(SCWindow *)w scale:(CGFloat)scale;
- (void)stop;
- (void)keyframe;
- (NSDictionary *)stats;
@end
void sendPreview(SCWindow *w, uint32_t epoch);
