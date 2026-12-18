#pragma once
#import "Link.h"
@class MWAutoUnlock;

@interface MWLoginWindow : NSWindow
- (instancetype)initWithLink:(Link *)link target:(id)target;
- (void)prepareAutoUnlock:(MWAutoUnlock *)option;
- (void)tick;
- (void)receiveLogin:(NSDictionary *)packet;
@end
