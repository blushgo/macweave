// Exercise the real controller without creating AppKit windows, opening SSH
// or touching the user's configured endpoint.
#import "Windows.h"
#import "LoginWindow.h"
#include <assert.h>

static BOOL localLock, active;
static int presentations, dismissals;

@interface TestApplication : NSObject
@end
@implementation TestApplication
- (BOOL)isActive {
    return active;
}
@end
static TestApplication *app;

@interface TestViewer : NSObject
@property(weak) id<NSWindowDelegate> delegate;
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
- (void)receiveLogin:(NSDictionary *)packet {}
- (void)tick {}
@end

#define main clientMain
#define MWLoginWindow TestViewer
#define isLocked() localLock
#define NSApp ((NSApplication *)(id)app)
#include "../Sources/Client/main.m"
#undef NSApp
#undef main
#undef MWLoginWindow
#undef isLocked

static void locked(BOOL allowed) {
    waiting = YES;
    linkSession = [Link new];
    [controller receive:@{@"event" : @"hello", @"v" : @(MWProtocolVersion), @"locked" : @YES, @"holding" : @YES,
                          @"ax" : @YES, @"sc" : @YES, @"loginView" : @(allowed)}];
    assert(waiting && remoteLocked && !connected);
}

static void login(void) {
    app = [TestApplication new];
    NSNotification *activation = [NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:app];
    controller = [Controller new];
    active = YES;
    locked(NO);
    [controller viewLogin:nil];
    assert(!loginWindow && !presentations);
    disconnect();

    locked(YES);
    assert(loginWindow && presentations == 1);
    [loginWindow close];
    [controller applicationDidBecomeActive:activation];
    assert(presentations == 1 && remoteLocked && waiting);
    [controller viewLogin:nil];
    assert(presentations == 2);
    [controller receive:@{@"event" : @"unlocked"}];
    assert(!loginWindow && dismissals == 2 && !waiting && !remoteLocked && nextTry > 0);
    disconnect();

    active = NO;
    connected = YES;
    linkSession = [Link new];
    [controller receive:@{@"event" : @"locked", @"loginView" : @YES}];
    assert(!loginWindow && !connected && waiting);
    active = YES;
    [controller applicationDidBecomeActive:activation];
    assert(loginWindow && presentations == 3);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:YES];
    assert(presentations == 4);
    disconnect();

    localLock = YES;
    locked(YES);
    assert(!loginWindow && presentations == 4);
    disconnect();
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
        windows();
        puts("OK: foreground lock viewer, dismissal, recovery and mirror shape transitions.");
    }
}
