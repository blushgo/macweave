// Drive the real lock viewer with a fake clock and power manager. No screen,
// login target, keyboard events or real display assertions are needed.
#import "Capture.h"
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <Carbon/Carbon.h>
#include <assert.h>

static double instant = 1;
static int holds, wakes, drops;
static BOOL protected, activity, failHold, failWake;
static IOReturn fixtureHold(CFStringRef type, CFStringRef name, CFStringRef reason, CFStringRef bundle,
                     CFStringRef details, CFTimeInterval timeout, CFStringRef action, IOPMAssertionID *out) {
    assert(CFEqual(type, kIOPMAssertPreventUserIdleDisplaySleep));
    assert(timeout == 20 && CFEqual(action, kIOPMAssertionTimeoutActionTurnOff));
    assert(!protected && !activity);
    holds++;
    if (failHold)
        return kIOReturnError;
    protected = YES;
    *out = 1;
    return kIOReturnSuccess;
}
static IOReturn fixtureWake(CFStringRef name, IOPMUserActiveType type, IOPMAssertionID *out) {
    assert(protected && !activity);
    wakes++;
    if (failWake)
        return kIOReturnError;
    activity = YES;
    *out = 2;
    return kIOReturnSuccess;
}
static IOReturn fixtureDrop(IOPMAssertionID value) {
    assert(protected);
    if (value == 2) {
        assert(activity);
        activity = NO;
    } else {
        assert(value == 1 && !activity);
        drops++;
        protected = NO;
    }
    return kIOReturnSuccess;
}

#define IOPMAssertionCreateWithDescription fixtureHold
#define IOPMAssertionDeclareUserActivity fixtureWake
#define IOPMAssertionRelease fixtureDrop
#define now() instant
#define CGSessionCopyCurrentDictionary() ((CFDictionaryRef)NULL)
#define CGDisplayIsActive(display) false
#include "../Sources/Host/LoginScreen.m"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation VideoLane
- (BOOL)renewLogin { return YES; }
- (uint32_t)loginSequence { return 7; }
- (BOOL)loginReady { abort(); } // A thumbnail must never ask for keyboard readiness.
- (void)stop {}
@end
#pragma clang diagnostic pop

static void previewOnly(void) {
    MWLoginScreen *screen = [MWLoginScreen new];
    NSString *view = NSUUID.UUID.UUIDString;
    NSDictionary *request = @{@"op":@"loginPreview", @"view":view, @"epoch":@2, @"wake":@NO};
    __block int replies = 0;
    void (^reply)(NSDictionary *) = ^(NSDictionary *packet) {
        assert([packet[@"event"] isEqual:@"loginPreview"] && [packet[@"view"] isEqual:view]);
        assert(!packet[@"ticket"] && !packet[@"keyboard"] && !packet[@"autoInput"]);
        if (replies++)
            assert([packet[@"sequence"] isEqual:@7]);
    };
    [screen handle:request reply:reply];
    assert(replies == 1);
    [screen setValue:[VideoLane new] forKey:@"lane"];
    instant += .3;
    [screen handle:request reply:reply];
    assert(replies == 2);
    instant += .3;
    [screen handle:@{@"op":@"loginFrame", @"view":view, @"epoch":@2, @"wake":@YES} reply:reply];
    [screen handle:@{@"op":@"loginPress", @"view":view, @"code":@36, @"flags":@0,
                     @"ticket":NSUUID.UUID.UUIDString, @"automatic":@YES} reply:reply];
    assert(!screen.submittedTicket && replies == 2 && !holds && !wakes);
    [screen handle:@{@"op":@"loginEnd", @"view":view} reply:reply];
    assert(![screen valueForKey:@"lane"]);
}

int main(void) {
    @autoreleasepool {
        previewOnly();
        MWLoginScreen *screen = [MWLoginScreen new];
        NSString *view = NSUUID.UUID.UUIDString;
        NSDictionary *request = @{@"op":@"loginFrame", @"view":view, @"epoch":@1, @"wake":@YES};
        NSDictionary *stop = @{@"op":@"loginEnd", @"view":view};
        void (^reply)(NSDictionary *) = ^(NSDictionary *packet) {
            assert([packet[@"result"] isEqual:@"asleep"]);
        };
        [screen handle:@{@"op":@"loginFrame", @"view":view, @"epoch":@0, @"wake":@YES} reply:reply];
        [screen handle:@{@"op":@"loginFrame", @"view":view, @"epoch":@1, @"wake":@NO} reply:reply];
        [screen handle:stop reply:reply];
        assert(!holds && !wakes);

        [screen handle:request reply:reply];
        for (int n = 0; n < 100; n++) {
            instant += .25;
            [screen handle:request reply:reply];
        }
        assert(holds == 1 && wakes == 1 && !activity && !drops);
        [screen handle:@{@"op":@"loginEnd", @"view":NSUUID.UUID.UUIDString} reply:reply];
        assert(!drops);
        [screen handle:stop reply:reply];
        [screen handle:stop reply:reply];
        assert(!protected && drops == 1);

        failHold = YES;
        [screen handle:request reply:reply];
        [screen handle:stop reply:reply];
        assert(holds == 2 && wakes == 1 && drops == 1);
        failHold = NO;
        failWake = YES;
        [screen handle:request reply:reply];
        assert(!protected && wakes == 2 && drops == 2);
        [screen handle:stop reply:reply];

        failWake = NO;
        [screen handle:request reply:reply];
        instant += MWLoginLifetime + .1;
        [screen checkLease];
        assert(!protected && drops == 3);
        [screen handle:request reply:reply];
        screen = nil; // Unlock or channel teardown.
        assert(!protected && drops == 4);
        MWBeginUnlockHandoff();
        MWBeginUnlockHandoff();
        assert(protected && holds == 6 && wakes == 4);
        MWEndUnlockHandoff();
        MWEndUnlockHandoff();
        assert(!protected && drops == 5);
        puts("OK: bounded display protection precedes wake, survives refresh and retires with the lock viewer.");
    }
}
