#import "Session.h"
#import "Login.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        for (NSString *op in @[@"loginFrame", @"loginPreview", @"loginPress", @"loginEnd"]) {
            assert(MWCanPost(YES, op) && !MWCanPost(NO, op));
        }
        for (NSString *op in @[@"transfer", @"down", @"key", @"lang", @"menu", @"appAudio", @"hello"]) {
            assert(MWCanPost(NO, op) && !MWCanPost(YES, op));
        }
        assert(MWCanPost(NO, @"ping") && MWCanPost(YES, @"ping"));
        assert(MWLoginEpoch(@17) == 17 && MWLoginEpoch(@(UINT32_MAX)) == UINT32_MAX);
        for (id n in @[@0, @YES, @(-1), @1.5, @0x100000000ULL, @"1", NSNull.null])
            assert(!MWLoginEpoch(n));
        assert(MWLoginKey(@0, @0) && MWLoginKey(@51, @0) && MWLoginKey(@36, @0));
        assert(MWLoginKey(@42, @(kCGEventFlagMaskShift)));
        assert(!MWLoginKey(@3, @(kCGEventFlagMaskCommand)) && !MWLoginKey(@3, @(kCGEventFlagMaskControl)));
        assert(!MWLoginKey(@53, @0) && !MWLoginKey(@48, @0) && !MWLoginKey(@122, @0));
        assert(!MWLoginKey(@(-1), @0) && !MWLoginKey(@0.5, @0) && !MWLoginKey(@NO, @0));
        assert(!MWLoginKey(@1, nil) && !MWLoginKey(@"7", @0) && !MWLoginKey(@2, @0x100000000ULL));
        NSString *a = NSUUID.UUID.UUIDString, *b = NSUUID.UUID.UUIDString;
        assert(!MWLoginUUID(@1) && !MWLoginUUID(@"invalid"));
        assert(MWLoginTicket(a, a, 4, b, 3, 4.1) && MWLoginTicket(b, a, 4, b, 3, 4.1));
        assert(!MWLoginTicket(a, a, 4, b, 3, 3.1) && !MWLoginTicket(b, a, 4, b, 3, 4.5));
        assert(!MWLoginTicket(a, a, 4, b, 3, 5.5) && !MWLoginTicket(a, b, 4, nil, 0, 4.2));
        assert(MWLoginTarget(12, 12, 1, 1, YES, YES));
        assert(!MWLoginTarget(12, 13, 1, 1, YES, YES) && !MWLoginTarget(0, 0, 1, 1, YES, YES));
        assert(!MWLoginTarget(12, 12, 1, 2, YES, YES) && !MWLoginTarget(12, 12, 1, 1, NO, YES));
        assert(!MWLoginTarget(12, 12, 1, 1, YES, NO));
    }
    // Neither a busy host nor missing permissions may yield a waiting session.
    for (int locked = 0; locked < 2; ++locked) {
        for (int canWait = 0; canWait < 2; ++canWait) {
            assert(beginSession(NO, NO, locked, canWait) == MWRefused);
            assert(beginSession(YES, YES, locked, canWait) == MWRefused);
            assert(checkScreen(MWAwaitHello, locked, canWait) == MWAwaitHello);
            assert(checkScreen(MWRefused, locked, canWait) == MWRefused);
        }
    }
    assert(beginSession(YES, NO, YES, NO) == MWRefused);
    assert(beginSession(YES, NO, NO, NO) == MWStreaming);
    assert(checkScreen(MWStreaming, YES, NO) == MWRefused);

    // Exercise both entering while locked and locking during a live session.
    for (int initiallyLocked = 0; initiallyLocked < 2; ++initiallyLocked) {
        MWSessionPhase phase = beginSession(YES, NO, initiallyLocked, YES);
        if (!initiallyLocked) {
            assert(phase == MWStreaming);
            assert(checkScreen(phase, NO, YES) == MWStreaming);
            phase = checkScreen(phase, YES, YES);
        }
        assert(phase == MWWaitingForUnlock);
        assert(checkScreen(phase, YES, YES) == MWWaitingForUnlock);
        phase = checkScreen(phase, NO, YES);
        assert(phase == MWReconnect);
        assert(checkScreen(phase, NO, YES) == MWReconnect);
        assert(checkScreen(phase, YES, YES) == MWReconnect);
        assert(beginSession(YES, NO, NO, YES) == MWStreaming);
    }
    puts("OK: lock negotiation, exclusivity and fresh-session resume.");
}
