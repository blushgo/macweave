#pragma once
#import "Wire.h"
#import "Platform.h"
#import <AVFoundation/AVFoundation.h>
@class MWEndpoint;

@protocol LinkEvents
- (void)receive:(NSDictionary *)msg;
- (void)preview:(NSData *)data header:(MWHeader)h;
- (void)present:(CMSampleBufferRef)sample header:(MWHeader)h;
- (void)linkFailed:(NSString *)reason;
@end
@interface Link : NSObject
@property(weak) id<LinkEvents> delegate;
@property(nonatomic, readonly, copy) NSString *unlockBinding;
@property(copy) NSDictionary *profile;
- (void)openEndpoint:(MWEndpoint *)endpoint syncWindows:(BOOL)enabled;
- (void)pauseInput;
- (uint32_t)nextLoginEpoch;
- (void)post:(NSDictionary *)msg;
- (void)close;
@end
