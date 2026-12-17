#pragma once
#import "Wire.h"
#import <CoreMedia/CoreMedia.h>

@interface Decoder : NSObject
@property(copy) void (^deliver)(MWHeader, CMSampleBufferRef);
- (BOOL)decode:(NSData *)data header:(MWHeader)h;
@end
