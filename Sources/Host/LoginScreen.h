#pragma once
#import <AppKit/AppKit.h>

// Returns zero unless this user's locked console is showing the system login process.
pid_t MWLoginOwner(void);
void MWCaptureLogin(void (^reply)(NSString *result, NSData *jpeg, pid_t owner));
void MWBeginUnlockHandoff(void);
void MWEndUnlockHandoff(void);

@interface MWLoginScreen : NSObject
@property(nonatomic, readonly, copy) NSString *submittedTicket;
- (void)handle:(NSDictionary *)command reply:(void (^)(NSDictionary *))reply;
@end
