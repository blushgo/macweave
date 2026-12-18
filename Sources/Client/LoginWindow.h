#pragma once
#import "Link.h"

@interface MWLoginWindow : NSWindow
- (instancetype)initWithLink:(Link *)link;
- (void)tick;
- (void)receiveLogin:(NSDictionary *)packet;
@end
