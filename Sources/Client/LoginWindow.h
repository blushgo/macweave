#pragma once
#import "Link.h"
@class MWAutoUnlock;

@interface MWLoginWindow : NSWindow
@property(nonatomic, readonly) BOOL autoUnlockConfirmed;
- (instancetype)initWithLink:(Link *)link target:(id)target;
- (void)prepareAutoUnlock:(MWAutoUnlock *)option;
- (void)tick;
- (void)present:(CMSampleBufferRef)sample epoch:(uint32_t)generation sequence:(uint32_t)sequence;
- (void)receiveLogin:(NSDictionary *)packet;
@end
