#pragma once
#import "Link.h"

@interface MWLoginWindow : NSWindow
- (instancetype)initWithLink:(Link *)link target:(id)target;
- (void)tick;
- (void)receiveLogin:(NSDictionary *)packet;
@end
