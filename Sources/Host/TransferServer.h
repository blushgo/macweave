#pragma once
#import "Transfer.h"

@interface MWTransferServer : NSObject
- (instancetype)initWithHome:(NSURL *)home
                        read:(NSString *(^)(void))read
                       write:(BOOL (^)(NSString *))write;
- (NSDictionary *)handle:(NSDictionary *)request allowed:(NSUInteger)flags time:(double)time;
- (void)expireAt:(double)time;
@end
