#pragma once
#import "Wire.h"
#import "Platform.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
BOOL sendPacket(NSData *packet);
BOOL congested(void);
void notifyClient(NSDictionary *msg);
@interface VideoLane : NSObject
@property(copy) NSString *audioToken;
- (void)follow:(SCWindow *)w scale:(CGFloat)scale;
- (void)followDesktop:(SCContentFilter *)filter size:(CGSize)size;
- (void)stop;
- (void)keyframe;
- (NSDictionary *)stats;
@end
BOOL sendPreview(SCWindow *w, uint32_t epoch, BOOL highResolution);
void sendDesktopPreview(SCContentFilter *filter, CGSize size, uint32_t token);
