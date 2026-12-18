#pragma once
#import "Link.h"
@class MWConnectionPanel;

// A selected device may lease filtered login video without a keyboard or an unlock option.
@interface MWLoginPreview : NSObject
- (instancetype)initWithLink:(Link *)link panel:(MWConnectionPanel *)panel;
- (void)tick;
- (void)receive:(NSDictionary *)reply;
- (void)present:(CMSampleBufferRef)sample header:(MWHeader)header;
- (void)stop;
@end
