// Exercise the host dispatcher with a pipe, no SSH, real windows, input or screen access.
#import "../Sources/Host/Access.h"
#import "../Sources/Host/Capture.h"
#import "../Sources/Host/Catalog.h"
#import "../Sources/Host/Bridge.h"
#include <assert.h>

static BOOL lockedSignal, trusted = YES;
static int starts, stops, inputs, loginRequests;
static int holds, releases;
void MWBeginUnlockHandoff(void) { holds++; }
void MWEndUnlockHandoff(void) { releases++; }
static BOOL syncing, indicatorWaiting, indicatorSync;
static void (^stopSession)(void);
void MWShowHostSettings(void) { abort(); }
void MWShowHostStatus(BOOL waiting, BOOL windows, BOOL desktop, void (^stop)(void)) {
    indicatorWaiting = waiting;
    indicatorSync = windows;
    stopSession = [stop copy];
}
BOOL syncingWindows(void) { return syncing; }
void startCatalog(BOOL enabled, NSDictionary *profile) { syncing = enabled; starts++; }
void endCatalog(void) { stops++; }
void releaseInput(void) {}
void shutdownDisplays(void) {}
void request(NSDictionary *d) { inputs++; }
int claimSession(void) { return 1; }
int relay(void) { abort(); }
int sessionChannel(NSString *token, BOOL output) { abort(); }

static int lockAttempts;
static int simulateLock(void) { lockAttempts++; lockedSignal = YES; return 0; }
#define MWLockProvider() ((int (*)(void))simulateLock)
#define main hostAppMain
#define isLocked() lockedSignal
#define CGPreflightScreenCaptureAccess() trusted
#define AXIsProcessTrusted() trusted
#include "../Sources/Host/main.m"
#undef main

@implementation MWLoginScreen
- (void)handle:(NSDictionary *)d reply:(void (^)(NSDictionary *))reply {
    loginRequests++;
    reply(@{@"event" : d[@"op"]});
}
@end

static int reader;
static NSDictionary *expect(NSString *event) {
    dispatch_sync(writer, ^{});
    struct pollfd f = {reader, POLLIN, 0};
    assert(!ended && poll(&f, 1, 100) == 1);
    MWHeader h;
    assert(ioRead(reader, &h, sizeof h) && validHeader(h) && h.kind == MWControl);
    NSMutableData *bytes = [NSMutableData dataWithLength:h.count];
    assert(ioRead(reader, bytes.mutableBytes, h.count));
    NSDictionary *m = decodeMessage(bytes);
    assert([m[@"event"] isEqual:event]);
    return m;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        NSString *scenario = [NSString stringWithUTF8String:argv[1]];
        int p[2];
        assert(pipe(p) == 0);
        reader = p[0];
        output = p[1];
        writer = dispatch_queue_create("test.lock", DISPATCH_QUEUE_SERIAL);
        BOOL desktopOnly = [scenario isEqual:@"desktop"];
        BOOL stopping = [scenario isEqual:@"stop"];
        BOOL explicitLock = [scenario isEqual:@"exitLock"];
        lockedSignal = !explicitLock && !desktopOnly && !stopping && ![scenario isEqual:@"live"];
        MWDesktopAllowed = ![scenario isEqual:@"private"];
        BOOL optIn = ![scenario isEqual:@"default"], viewer = ![scenario isEqual:@"legacy"];
        [NSUserDefaults.standardUserDefaults registerDefaults:@{MWAllowLogin : @(optIn)}];
        BOOL video = ![scenario isEqual:@"still"];
        BOOL allowed = optIn && viewer && video && MWDesktopAllowed;
        NSMutableDictionary *hello = [@{@"op":@"hello", @"v":@1, @"waitForUnlock":@YES,
                                        @"loginView":@(viewer), @"loginVideo":@(video)} mutableCopy];
        if (desktopOnly)
            hello[@"syncWindows"] = @NO;
        hello[@"viewer"] = stopping ? @"invalid\nname" : @"Sample Viewer";
        handle(hello);
        NSDictionary *reply = expect(@"hello");
        assert([reply[@"holding"] boolValue] == lockedSignal);
        assert(stopSession && indicatorWaiting == lockedSignal && indicatorSync == syncing);
        assert([reply[@"videoSettings"] isEqual:@YES] && [reply[@"shareDesktop"] boolValue] == MWDesktopAllowed);
        assert([reply[@"loginVideo"] boolValue] == allowed);
        assert([reply[@"loginView"] boolValue] == (lockedSignal && allowed));
        assert([reply[@"loginPreview"] isEqual:@(lockedSignal && allowed)]);
        assert([reply[@"unlockAccount"] isEqual:(allowed ? NSUserName() : @"")]);
        assert(!lockAttempts && [reply[@"visibility"] isEqual:@YES]);
        assert(stopping ? !MWViewerLabel : [MWViewerLabel isEqual:@"Sample Viewer"]);
        if (explicitLock) {
            assert([reply[@"lockOnExit"] isEqual:@YES]);
            handle(@{@"op":@"lockAndDisconnect"});
            handle(@{@"op":@"lockAndDisconnect"});
            assert(phase == MWRefused && lockAttempts == 1 && lockedSignal && stops == 1);
            return 0;
        }
        if (stopping) {
            dispatch_suspend(writer);
            notifyClient(@{@"event":@"list"});
            stopSession();
            handle(@{@"op":@"key"});
            dispatch_resume(writer);
            expect(@"hostStopped");
            assert(phase == MWRefused && stops == 1 && !inputs && !lockedSignal);
            return 0;
        }
        if (!lockedSignal) {
            assert(phase == MWStreaming && starts == 1);
            assert([reply[@"windowSync"] isEqual:@YES] && syncing == !desktopOnly);
            NSData *preview = pack((MWHeader){.kind=MWPreview, .wid=7, .epoch=1}, [NSMutableData dataWithLength:1]);
            dispatch_suspend(writer);
            assert(sendPacket(preview) == !desktopOnly);
            notifyClient(@{@"event":@"list", @"syncWindows":@YES, @"rows":@[@"stale"]});
            notifyClient(@{@"event":@"menus"});
            syncing = NO;
            assert(!sendPacket(preview));
            notifyClient(@{@"event":@"list", @"syncWindows":@NO, @"rows":@[]});
            dispatch_resume(writer);
            assert([expect(@"list")[@"syncWindows"] isEqual:@NO]);
            assert(!holds);
            handle(@{@"op":@"unlockHandoff"});
            handle(@{@"op":@"unlockHandoff"});
            assert(holds == 1 && !releases);
            handle(@{@"op" : @"loginFrame"});
            handle(@{@"op" : @"loginPreview"});
            handle(@{@"op" : @"loginPress"});
            assert(!loginRequests && !inputs);
            dispatch_suspend(writer);
            notifyClient(@{@"event" : @"list"});
            assert(queued > 0);
            lockedSignal = YES;
            handle(@{@"op" : @"key"});
            dispatch_resume(writer);
            NSDictionary *lockNotice = expect(@"locked");
            assert([lockNotice[@"loginView"] boolValue] && stops == 1);
            assert([lockNotice[@"loginPreview"] isEqual:@YES]);
            assert(releases == 1);
        }
        assert(phase == MWWaitingForUnlock && indicatorWaiting);
        handle(@{@"op":@"unlockHandoff"});
        assert(holds == ((desktopOnly || [scenario isEqual:@"live"]) ? 1 : 0));
        assert(!sendPacket(message(@{@"event" : @"list"})));
        for (NSString *op in @[@"key", @"move", @"menu", @"lang", @"transfer", @"appAudio", @"loginPress"])
            handle(@{@"op" : op});
        assert(!inputs && !loginRequests);
        trusted = NO;
        handle(@{@"op" : @"loginFrame"});
        handle(@{@"op" : @"loginPreview"});
        assert(!loginRequests);
        trusted = YES;
        handle(@{@"op" : @"loginPreview"});
        assert(loginRequests == (int)allowed);
        if (allowed)
            expect(@"loginPreview");
        NSString *submitted = [scenario isEqual:@"locked"] ? NSUUID.UUID.UUIDString : nil;
        if (submitted)
            [loginScreen setValue:submitted forKey:@"submittedTicket"];
        handle(@{@"op" : @"ping"});
        expect(@"pong");

        // Closing a viewer retires queued video even when the Mac stays locked.
        if (allowed) {
            __block BOOL visible = YES;
            dispatch_suspend(writer);
            assert(sendLoginVideo(message(@{@"event":@"stale"}), ^BOOL{ return visible; }));
            visible = NO;
            dispatch_resume(writer);
            handle(@{@"op":@"ping"});
            expect(@"pong");
        }
        // An already queued lock frame must not outlive the waiting phase.
        dispatch_suspend(writer);
        handle(@{@"op" : @"loginFrame"});
        assert((queued > 0) == allowed);
        lockedSignal = NO;
        checkSession();
        dispatch_resume(writer);
        assert([expect(@"unlocked")[@"submittedTicket"] ?: @"" isEqual:submitted ?: @""]);
        handle(@{@"op" : @"loginPress"});
        handle(@{@"op" : @"key"});
        assert(phase == MWReconnect && !inputs && loginRequests == (allowed ? 2 : 0));
    }
}
