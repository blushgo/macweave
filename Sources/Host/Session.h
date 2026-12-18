#pragma once
#import <Foundation/Foundation.h>

// Unlock requires a fresh handshake. A channel that has seen a lock must
// never process desktop input again, including commands still queued in the pipe.
typedef NS_ENUM(int, MWSessionPhase) {
    MWAwaitHello,
    MWStreaming,
    MWWaitingForUnlock,
    MWReconnect,
    MWRefused,
};

static inline MWSessionPhase beginSession(BOOL authorized, BOOL busy, BOOL locked, BOOL canWait) {
    if (!authorized || busy)
        return MWRefused;
    if (locked)
        return canWait ? MWWaitingForUnlock : MWRefused;
    return MWStreaming;
}

static inline MWSessionPhase checkScreen(MWSessionPhase phase, BOOL locked, BOOL canWait) {
    if (phase == MWStreaming && locked)
        return canWait ? MWWaitingForUnlock : MWRefused;
    if (phase == MWWaitingForUnlock && !locked)
        return MWReconnect;
    return phase;
}
