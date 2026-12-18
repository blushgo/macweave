#pragma once
#import <Foundation/Foundation.h>

BOOL MWDockEnabled(void);
void MWSetDockEnabled(BOOL enabled);

typedef void (^MWDockPick)(pid_t helperPID, NSNumber *window, NSNumber *owner);

@interface MWDock : NSObject
@property(copy) NSString *peerName;
@property(copy) void (^requestIcon)(NSDictionary *request);
- (instancetype)initWithHelpers:(NSURL *)helpers pick:(MWDockPick)pick;
- (void)update:(NSArray<NSDictionary *> *)rows front:(NSNumber *)front;
- (void)receiveIcon:(NSDictionary *)packet;
- (void)reset;
@end
