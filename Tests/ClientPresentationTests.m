// Exercise the real controller without creating AppKit windows, opening SSH
// or touching the user's configured endpoint.
#import "Preferences.h"
#import "Windows.h"
#import "LoginWindow.h"
#import "AutoUnlock.h"
#include <assert.h>

static BOOL localLock, active;
static int videoFrames, discarded;
static BOOL disabled;
static NSMutableArray *syncChanges;
@interface TestPreferences : NSObject
@end
@implementation TestPreferences
+ (instancetype)standardUserDefaults { return [self new]; }
- (void)setBool:(BOOL)value forKey:(NSString *)key {
    assert([key isEqual:@"DisableWindowSync"]);
    disabled = value;
}
- (BOOL)boolForKey:(NSString *)key { return disabled; }
@end
@interface TestMirror : NSObject
@end
@implementation TestMirror
- (void)discard { discarded++; }
@end
static int presentations, dismissals, prepared, handoffs;

@interface TestLink : Link
@end
@implementation TestLink
- (NSString *)unlockBinding { return @"synthetic"; }
- (void)post:(NSDictionary *)message {
    if ([message[@"op"] isEqual:@"syncWindows"])
        [syncChanges addObject:message[@"enabled"]];
    if ([message[@"op"] isEqual:@"unlockHandoff"])
        handoffs++;
}
@end

@interface TestOption : MWAutoUnlock
@end
@implementation TestOption
- (BOOL)enabled { return YES; }
- (BOOL)matches:(NSString *)value { return [value isEqual:@"synthetic"]; }
@end

@interface TestApplication : NSObject
@end
@implementation TestApplication
- (void)activateIgnoringOtherApps:(BOOL)activate {}
- (BOOL)isActive {
    return active;
}
@end
static TestApplication *app;

@interface TestViewer : NSObject
@property(weak) id<NSWindowDelegate> delegate;
@property BOOL autoUnlockConfirmed;
@end
@implementation TestViewer
- (instancetype)initWithLink:(Link *)link target:(id)target {
    assert(link && target);
    return [super init];
}
- (void)makeKeyAndOrderFront:(id)sender {
    presentations++;
}
- (void)close {
    dismissals++;
    [_delegate windowWillClose:[NSNotification notificationWithName:NSWindowWillCloseNotification object:self]];
}
- (void)present:(CMSampleBufferRef)s epoch:(uint32_t)e sequence:(uint32_t)n { videoFrames++; }
- (void)receiveLogin:(NSDictionary *)packet {}
- (void)prepareAutoUnlock:(MWAutoUnlock *)option { prepared++; }
- (void)tick {}
@end

#define NSUserDefaults TestPreferences
#define main clientMain
#define MWLoginWindow TestViewer
#define isLocked() localLock
#define NSApp ((NSApplication *)(id)app)
#include "../Sources/Client/main.m"
#undef NSUserDefaults
#undef NSApp
#undef main
#undef MWLoginWindow
#undef isLocked

static void locked(BOOL allowed) {
    waiting = YES;
    linkSession = [Link new];
    [controller receive:@{@"event" : @"hello", @"v" : @(MWProtocolVersion), @"locked" : @YES, @"holding" : @YES,
                          @"ax" : @YES, @"sc" : @YES, @"loginVideo":@YES, @"loginView" : @(allowed)}];
    assert(waiting && remoteLocked && !connected);
}

static void login(void) {
    app = [TestApplication new];
    NSNotification *activation = [NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:app];
    controller = [Controller new];
    active = YES;
    waiting = YES;
    linkSession = [Link new];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                          @"ax":@YES, @"sc":@YES, @"loginView":@YES}];
    assert(remoteLocked && waiting && !canViewLogin && !loginWindow);
    disconnect();
    locked(NO);
    [controller viewLogin:nil];
    assert(!loginWindow && !presentations);
    disconnect();

    locked(YES);
    assert(loginWindow && presentations == 1);
    MWHeader h = {.kind = MWLoginVideo, .wid = MWLoginID, .epoch = 4, .sequence = 1};
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    h.kind = MWVideo;
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    [loginWindow close];
    [controller applicationDidBecomeActive:activation];
    assert(presentations == 1 && remoteLocked && waiting);
    [controller viewLogin:nil];
    assert(presentations == 2);
    [controller receive:@{@"event" : @"unlocked"}];
    assert(!loginWindow && dismissals == 2 && !waiting && !remoteLocked && nextTry > 0);
    h.kind = MWLoginVideo;
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    disconnect();

    active = NO;
    connected = YES;
    linkSession = [Link new];
    [controller receive:@{@"event" : @"locked", @"loginVideo":@YES, @"loginView" : @YES}];
    assert(!loginWindow && !connected && waiting);
    active = YES;
    [controller applicationDidBecomeActive:activation];
    assert(loginWindow && presentations == 3);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:YES];
    assert(presentations == 3 && waiting && remoteLocked && !prepared);
    [controller viewLogin:nil];
    assert(presentations == 4 && !prepared);
    disconnect();

    localLock = YES;
    locked(YES);
    assert(!loginWindow && presentations == 4);
    disconnect();

    localLock = NO;
    endpoint = [[MWEndpoint alloc] initWithUser:@"tester" source:@"192.0.2.1" address:@"192.0.2.2"];
    autoUnlock = [[TestOption alloc] initWithDefaults:nil keychain:NULL];
    assert(!desktopLaunch(nil, kAEOpenApplication));
    launchConnection(NO);
    assert(!linkSession && !waiting && !foregroundConnect);
    for (int i = 0; i < 5; i++) {
        active = i != 2;
        foregroundConnect = i != 1;
        waiting = YES;
        linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                              @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@(i != 4),
                              @"unlockAccount":i == 3 ? @"other" : @"tester"}];
        active = YES;
        [controller applicationDidBecomeActive:activation];
        [controller viewLogin:nil];
        assert(prepared == 1);
        disconnect();
    }
    connected = YES;
    unlockAccountMatches = YES;
    linkSession = [TestLink new];
    [controller receive:@{@"event":@"locked", @"loginVideo":@YES, @"loginView":@YES}];
    assert(loginWindow && prepared == 1);
    disconnect();

    for (int i = 0; i < 6; i++) {
        waiting = foregroundConnect = active = YES;
        linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                              @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@YES, @"unlockAccount":@"tester"}];
        loginWindow.autoUnlockConfirmed = i != 1;
        [controller receive:@{@"event":@"unlocked"}];
        assert(!remoteLocked && nextTry && !foregroundConnect);
        if (i == 2)
            resumeDeadline = now() - 1;
        if (i == 3)
            resumeBinding = @"changed";
        if (i == 4)
            [controller applicationWillResignActive:
                [NSNotification notificationWithName:NSApplicationWillResignActiveNotification object:app]];
        waiting = YES;
        linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@NO,
                              @"ax":@YES, @"sc":@YES, @"unlockAccount":i == 5 ? @"other" : @"tester"}];
        assert(connected && !resumeBinding && handoffs == 1);
        disconnect();
    }
}

static void windowSync(void) {
    // No real connection, windows or persisted preferences.
    assert(syncWindows);
    active = YES;
    waiting = YES;
    linkSession = [TestLink new];
    syncChanges = [NSMutableArray array];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@NO, @"windowSync":@YES,
                          @"videoSettings":@YES, @"shareDesktop":@YES, @"allowAudio":@NO,
                          @"sc":@YES, @"ax":@YES}];
    assert(hostSupportsVideo && [hostPermissions[@"desktop"] boolValue] && ![hostPermissions[@"audio"] boolValue]);
    assert(connected && hostSupportsSync);
    twins = [@{@3:[TestMirror new]} mutableCopy];
    [controller toggleWindowSync:nil];
    assert(disabled && !syncWindows && !twins.count && discarded == 1 && connected);
    assert([syncChanges isEqual:@[@NO]]);
    // Even a late list from an old host must not recreate a mirror. Desktop
    // keys still need a valid identity from the row or a desktop-only list.
    [controller receive:@{@"event":@"list", @"front":@3,
                          @"rows":@[@{@"id":@3, @"pid":@5, @"rect":@[@0,@0,@300,@200]}]}];
    assert(!twins.count && [desktopFocus[@"id"] isEqual:@3] && [desktopFocus[@"pid"] isEqual:@5]);
    [controller receive:@{@"event":@"list", @"syncWindows":@NO, @"front":@4, @"focusPID":@7, @"rows":@[]}];
    assert(!twins.count && [desktopFocus[@"id"] isEqual:@4] && [desktopFocus[@"pid"] isEqual:@7]);
    [controller receive:@{@"event":@"list", @"front":@0, @"rows":@[]}];
    assert(!desktopFocus && !twins.count);
    [controller toggleWindowSync:nil];
    assert(!disabled && syncWindows && connected && [syncChanges isEqual:(@[@NO,@YES])]);
    [controller receive:@{@"event":@"hostStopped"}];
    assert(!connected && !waiting && !nextTry && !linkSession && !hostSupportsVideo && !hostPermissions);
    [controller toggleWindowSync:nil];
    assert(disabled && !syncWindows && syncChanges.count == 2);
    [controller toggleWindowSync:nil];
    assert(syncWindows && !disabled);
}
static void homeNavigation(void) {
    // A Dock reopen must never initiate a connection, including after a stop.
    assert(endpoint && homeMode() == MWDisconnected);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:NO];
    assert(!linkSession && !waiting && !foregroundConnect && homeMode() == MWDisconnected);
    nextTry = now() + 9;
    assert(homeMode() == MWRetrying);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:YES];
    assert(!linkSession && !waiting && nextTry);
    nextTry = 0;
    waiting = YES;
    assert(homeMode() == MWConnecting);
    remoteLocked = YES;
    assert(homeMode() == MWLocked);
    canViewLogin = YES;
    assert(homeMode() == MWCanViewLogin);
    canViewLogin = remoteLocked = waiting = NO;
    connected = YES;
    linkSession = [TestLink new];
    Link *same = linkSession;
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:NO];
    assert(linkSession == same && homeMode() == MWDiscovering);
    latestSeq = 1;
    assert(homeMode() == MWNoWindows);
    syncWindows = NO;
    assert(homeMode() == MWNoDesktop);
    assert(!roundTrip(5));
    pingSent(5);
    pongReceived(5.003);
    assert(roundTrip(6) && fabs(heartbeat.rtt - 3.) < .001);
    assert(!roundTrip(10));
    pingSent(11);
    pingSent(13);
    pongReceived(13.01);
    assert(!roundTrip(13.02));
    pingSent(14);
    pongReceived(14.005);
    assert(roundTrip(14.1));
    disconnect();
    assert(!roundTrip(14.2));
    endpoint = nil;
    assert(homeMode() == MWNeedsEndpoint);
}
static void windows(void) {
    MWWindowShape normal = MWMirrorShape(@{}, NO);
    assert(normal.shadow && normal.radius > 0);
    assert(MWMirrorShape(@{@"kind" : @"dialog"}, NO).shadow);
    assert(!MWMirrorShape(@{@"kind" : @"sheet"}, NO).shadow);
    assert(!MWMirrorShape(@{@"kind" : @"popover"}, NO).shadow);
    assert(!MWMirrorShape(@{@"kind" : @"dialog", @"parent" : @6}, NO).shadow);
    for (int i = 1; i <= 3; i++) {
        MWWindowShape full = MWMirrorShape(@{@"full" : @(i & 1)}, (i & 2) != 0);
        assert(!full.shadow && full.radius == 0);
    }
}

int main(void) {
    @autoreleasepool {
        login();
        windowSync();
        homeNavigation();
        windows();
        puts("OK: lock viewer, recovery, desktop-only focus, window sync and mirror shape transitions.");
    }
}
