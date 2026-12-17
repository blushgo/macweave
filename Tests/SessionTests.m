#import "Session.h"
#include <assert.h>

int main(void) {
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
