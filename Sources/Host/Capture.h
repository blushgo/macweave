#pragma once
#import "Wire.h"
#import "Platform.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
BOOL sendPacket(NSData *packet);
BOOL congested(void);
BOOL sendLoginVideo(NSData *packet, BOOL (^valid)(void));
void notifyClient(NSDictionary *msg);
@interface VideoLane : NSObject
@property(copy) NSString *audioToken;
@property(nonatomic, copy) NSDictionary *profile;
- (void)follow:(SCWindow *)w scale:(CGFloat)scale;
- (void)followDesktop:(SCContentFilter *)filter size:(CGSize)size;
- (BOOL)followLogin:(SCContentFilter *)filter size:(CGSize)size epoch:(uint32_t)epoch preview:(BOOL)preview
             valid:(BOOL (^)(void))valid;
- (BOOL)renewLogin;
- (BOOL)loginReady;
- (uint32_t)loginSequence;
- (void)stop;
- (void)keyframe;
- (NSDictionary *)stats;
@end
BOOL sendPreview(SCWindow *w, uint32_t epoch, BOOL highResolution);
void sendDesktopPreview(SCContentFilter *filter, CGSize size, uint32_t token);
