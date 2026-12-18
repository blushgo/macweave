// Exercise the real controller without opening SSH or using a saved endpoint.
// Only the opt-in AppKit case creates windows, with synthetic contents.
#import "Preferences.h"
#import "Windows.h"
#import "LoginWindow.h"
#import "AutoUnlock.h"
#import "LoginSample.h"
#include <assert.h>

static BOOL localLock, active;
static int videoFrames, discarded;
static NSMutableArray *syncChanges;
@interface TestMirror : NSObject
@property(weak) id<MWWindowSession> session;
@property(copy) NSDictionary *row;
@property BOOL currentFrame, ready, changing, desktop;
@property(getter=isKeyWindow) BOOL keyWindow;
@property(getter=isMiniaturized) BOOL miniaturized;
@property double seen;
@property unsigned epoch, birth;
@property int frames;
@end
@implementation TestMirror
- (void)still:(NSData *)image { self.currentFrame = YES; self.frames++; }
- (void)presentSample:(CMSampleBufferRef)sample { self.currentFrame = YES; self.frames++; }
- (void)discard { discarded++; }
@end
static int presentations, dismissals, prepared, handoffs;

@interface TestLink : Link
@property(nonatomic, copy) NSDictionary *selection;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *messages;
@end
@implementation TestLink
- (NSString *)unlockBinding { return @"synthetic"; }
- (void)post:(NSDictionary *)message {
    if (!_messages)
        _messages = [NSMutableArray array];
    [_messages addObject:message];
    if ([message[@"op"] isEqual:@"view"])
        self.selection = message;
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
- (NSWindow *)modalWindow { return nil; }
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


#define main clientMain
#define MWLoginWindow TestViewer
#define isLocked() localLock
#define NSApp ((NSApplication *)(id)app)
// Compile the controller and application delegate with the substitutions above.
// Tools/test.sh leaves these files out of the separately compiled client sources.
#include "../Sources/Client/Library.m"
#include "../Sources/Client/Controller.m"
#include "../Sources/Client/Controller+Menus.m"
#include "../Sources/Client/Controller+Login.m"
#include "../Sources/Client/Controller+Messages.m"
#include "../Sources/Client/main.m"

#undef NSApp
#undef main
#undef MWLoginWindow
#undef isLocked


// Never read or change the installed application's preferences.
@interface TestController : Controller
@property(strong) NSUserDefaults *sandbox;
@property(copy) NSString *suite;
@end
@implementation TestController
- (NSUserDefaults *)defaults {
    if (!_sandbox) {
        _suite = NSUUID.UUID.UUIDString;
        _sandbox = [[NSUserDefaults alloc] initWithSuiteName:_suite];
    }
    return _sandbox;
}
- (void)dealloc {
    if (_suite)
        [_sandbox removePersistentDomainForName:_suite];
}
@end

static void locked(BOOL allowed) {
    controller->waiting = YES;
    controller->linkSession = [Link new];
    [controller receive:@{@"event" : @"hello", @"v" : @(MWProtocolVersion), @"locked" : @YES, @"holding" : @YES,
                          @"ax" : @YES, @"sc" : @YES, @"loginVideo":@YES, @"loginView" : @(allowed)}];
    assert(controller->waiting && controller->remoteLocked && !controller->connected);
}

static void login(void) {
    app = [TestApplication new];
    NSNotification *activation = [NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:app];
    controller = [TestController new];
    active = YES;
    controller->waiting = YES;
    controller->linkSession = [Link new];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                          @"ax":@YES, @"sc":@YES, @"loginView":@YES}];
    assert(controller->remoteLocked && controller->waiting && !controller->canViewLogin && !controller->loginWindow);
    [controller disconnect];
    locked(NO);
    [controller viewLogin:nil];
    assert(!controller->loginWindow && !presentations);
    [controller disconnect];

    locked(YES);
    assert(controller->loginWindow && presentations == 1);
    MWHeader h = {.kind = MWLoginVideo, .wid = MWLoginID, .epoch = 4, .sequence = 1};
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    h.kind = MWVideo;
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    [controller->loginWindow close];
    [controller applicationDidBecomeActive:activation];
    assert(presentations == 1 && controller->remoteLocked && controller->waiting);
    [controller viewLogin:nil];
    assert(presentations == 2);
    [controller receive:@{@"event" : @"unlocked"}];
    assert(!controller->loginWindow && dismissals == 2 && !controller->waiting && !controller->remoteLocked && controller->nextTry > 0);
    h.kind = MWLoginVideo;
    [controller present:NULL header:h];
    assert(videoFrames == 1);
    [controller disconnect];

    active = NO;
    controller->connected = YES;
    controller->linkSession = [Link new];
    [controller receive:@{@"event" : @"locked", @"loginVideo":@YES, @"loginView" : @YES}];
    assert(!controller->loginWindow && !controller->connected && controller->waiting);
    active = YES;
    [controller applicationDidBecomeActive:activation];
    assert(controller->loginWindow && presentations == 3);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:YES];
    assert(presentations == 3 && controller->waiting && controller->remoteLocked && !prepared);
    [controller viewLogin:nil];
    assert(presentations == 4 && !prepared);
    [controller disconnect];

    localLock = YES;
    locked(YES);
    assert(!controller->loginWindow && presentations == 4);
    [controller disconnect];

    localLock = NO;
    controller->endpoint = [[MWEndpoint alloc] initWithUser:@"tester" source:@"192.0.2.1" address:@"192.0.2.2"];
    controller->autoUnlock = [[TestOption alloc] initWithDefaults:nil keychain:NULL];
    assert(!desktopLaunch(nil, kAEOpenApplication));
    [controller launchConnection:NO];
    assert(!controller->linkSession && !controller->waiting && !controller->foregroundConnect);
    for (int i = 0; i < 5; i++) {
        active = i != 2;
        controller->foregroundConnect = i != 1;
        controller->waiting = YES;
        controller->linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                              @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@(i != 4),
                              @"unlockAccount":i == 3 ? @"other" : @"tester"}];
        active = YES;
        [controller applicationDidBecomeActive:activation];
        [controller viewLogin:nil];
        assert(prepared == 1);
        [controller disconnect];
    }
    controller->connected = YES;
    controller->unlockAccountMatches = YES;
    controller->linkSession = [TestLink new];
    [controller receive:@{@"event":@"locked", @"loginVideo":@YES, @"loginView":@YES}];
    assert(controller->loginWindow && prepared == 1);
    [controller disconnect];

    for (int i = 0; i < 6; i++) {
        controller->waiting = controller->foregroundConnect = active = YES;
        controller->linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                              @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@YES, @"unlockAccount":@"tester"}];
        controller->loginWindow.autoUnlockConfirmed = i != 1;
        [controller receive:@{@"event":@"unlocked"}];
        assert(!controller->remoteLocked && controller->nextTry && !controller->foregroundConnect);
        if (i == 2)
            controller->resumeDeadline = now() - 1;
        if (i == 3)
            controller->resumeBinding = @"changed";
        if (i == 4)
            [controller applicationWillResignActive:
                [NSNotification notificationWithName:NSApplicationWillResignActiveNotification object:app]];
        controller->waiting = YES;
        controller->linkSession = [TestLink new];
        [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@NO,
                              @"ax":@YES, @"sc":@YES, @"unlockAccount":i == 5 ? @"other" : @"tester"}];
        assert(controller->connected && !controller->resumeBinding && handoffs == 1);
        [controller disconnect];
    }
}

// Drive the device list with a synthetic locked session. No window server or SSH.
@interface TestHome : NSObject
@property(getter=isKeyWindow) BOOL keyWindow;
@property BOOL visible;
@property NSUInteger samples;
@end
@implementation TestHome
- (BOOL)isVisible { return self.visible; }
- (BOOL)isMiniaturized { return NO; }
- (NSWindowOcclusionState)occlusionState { return NSWindowOcclusionStateVisible; }
- (void)makeKeyAndOrderFront:(id)sender { self.keyWindow = self.visible = YES; }
- (void)orderOut:(id)sender { self.keyWindow = self.visible = NO; }
- (void)renderPreview:(NSImage *)image locked:(BOOL)locked { assert(!image); }
- (void)renderDevice:(MWEndpoint *)d mode:(MWHomeMode)m state:(NSString *)s sharing:(NSString *)a
               video:(NSString *)v latency:(NSString *)l hint:(NSString *)h {}
- (BOOL)presentLoginPreview:(CMSampleBufferRef)sample { _samples++; return YES; }
- (void)clearLoginPreview { _samples = 0; }
@end

static void loginThumbnail(void) {
    int before = prepared, opened = presentations;
    TestHome *home = [TestHome new];
    status = (id)home;
    [home makeKeyAndOrderFront:nil];
    active = controller->connected = YES;
    TestLink *wire = [TestLink new];
    controller->linkSession = wire;
    [controller receive:@{@"event":@"locked", @"loginVideo":@YES, @"loginView":@YES, @"loginPreview":@YES}];
    [controller tick];
    assert(!controller->loginWindow && home.keyWindow && presentations == opened);
    NSDictionary *request = wire.messages.firstObject;
    assert([request[@"op"] isEqual:@"loginPreview"] && [request[@"epoch"] unsignedIntValue]);
    assert(!request[@"ticket"] && !request[@"automatic"] && prepared == before);
    CMSampleBufferRef sample = createTestLoginSample(1280, 720);
    MWHeader h = {.wid=MWLoginID, .kind=MWLoginVideo, .epoch=[request[@"epoch"] unsignedIntValue], .sequence=1};
    [controller present:sample header:h];
    [controller present:sample header:h];
    assert(home.samples == 1);
    home.keyWindow = NO;
    [controller tick];
    assert(!home.samples);
    assert([wire.messages.lastObject[@"op"] isEqual:@"loginEnd"]);
    assert([wire.messages.lastObject[@"view"] isEqual:request[@"view"]]);
    home.keyWindow = YES;
    [controller tick];
    NSDictionary *again = wire.messages.lastObject;
    assert([again[@"op"] isEqual:@"loginPreview"] && ![again[@"view"] isEqual:request[@"view"]]);
    assert([again[@"epoch"] unsignedIntValue] > [request[@"epoch"] unsignedIntValue]);
    [controller present:sample header:h];
    assert(!home.samples);
    h.epoch = [again[@"epoch"] unsignedIntValue];
    [controller present:sample header:h];
    assert(home.samples == 1);
    [controller receive:@{@"event":@"loginPreview", @"result":@"expired",
                          @"view":request[@"view"], @"epoch":request[@"epoch"]}];
    assert(home.samples == 1);
    [controller receive:@{@"event":@"loginPreview", @"result":@"expired",
                          @"view":again[@"view"], @"epoch":again[@"epoch"]}];
    assert(!home.samples && [wire.messages.lastObject[@"op"] isEqual:@"loginEnd"]);
    [controller tick];
    NSDictionary *retry = wire.messages.lastObject;
    assert([retry[@"epoch"] unsignedIntValue] > h.epoch && [retry[@"wake"] isEqual:@NO]);
    [controller present:sample header:h];
    assert(!home.samples);
    h.epoch = [retry[@"epoch"] unsignedIntValue];
    [controller present:sample header:h];
    assert(home.samples == 1);
    CFRelease(sample);
    [controller viewLogin:nil];
    assert(!home.samples);
    assert([wire.messages.lastObject[@"op"] isEqual:@"loginEnd"]);
    assert(!home.visible && presentations == opened + 1 && prepared == before);
    [controller disconnect];
    [home makeKeyAndOrderFront:nil];
    controller->waiting = controller->foregroundConnect = YES;
    controller->linkSession = [TestLink new];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                          @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@YES, @"loginPreview":@YES,
                          @"unlockAccount":@"tester"}];
    assert(!home.visible && prepared == before + 1 && !controller->loginPreview);
    [controller disconnect];
    // A preview-capable peer with no matching enrollment stays in the device list.
    [home makeKeyAndOrderFront:nil];
    controller->waiting = controller->foregroundConnect = YES;
    controller->linkSession = [TestLink new];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                          @"ax":@YES, @"sc":@YES, @"loginVideo":@YES, @"loginView":@YES, @"loginPreview":@YES,
                          @"unlockAccount":@"other"}];
    [controller tick];
    assert(home.keyWindow && prepared == before + 1 && !controller->loginWindow && controller->loginPreview);
    [controller applicationWillResignActive:nil];
    active = NO;
    [controller tick];
    assert(!controller->loginPreview);
    active = YES;
    [controller applicationDidBecomeActive:nil];
    [controller tick];
    assert(controller->loginPreview && !controller->loginWindow && prepared == before + 1);
    TestController *original = (id)controller;
    TestController *other = [TestController new];
    [other activateSession];
    assert(!original->loginPreview && original->remoteLocked);
    [original activateSession];
    [controller tick];
    assert(controller->loginPreview && prepared == before + 1);
    [controller receive:@{@"event":@"unlocked"}];
    assert(!controller->loginPreview && controller->nextTry > 0 && !controller->remoteLocked);
    [controller disconnect];
    status = nil;
}

static void windowSync(void) {
    // No real connection, windows or persisted preferences.
    assert(controller->syncWindows);
    active = YES;
    controller->waiting = YES;
    controller->linkSession = [TestLink new];
    syncChanges = [NSMutableArray array];
    [controller receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@NO, @"windowSync":@YES,
                          @"videoSettings":@YES, @"shareDesktop":@YES, @"allowAudio":@NO,
                          @"sc":@YES, @"ax":@YES}];
    assert(controller->hostSupportsVideo && [controller->hostPermissions[@"desktop"] boolValue] && ![controller->hostPermissions[@"audio"] boolValue]);
    assert(controller->connected && controller->hostSupportsSync);
    controller->twins = [@{@3:[TestMirror new]} mutableCopy];
    [controller toggleWindowSync:nil];
    assert([controller preference:MWDisableWindowSync] && !controller->syncWindows && !controller->twins.count && discarded == 1 && controller->connected);
    assert([syncChanges isEqual:@[@NO]]);
    // Even a late list from an old host must not recreate a mirror. Desktop
    // keys still need a valid identity from the row or a desktop-only list.
    [controller receive:@{@"event":@"list", @"front":@3,
                          @"rows":@[@{@"id":@3, @"pid":@5, @"rect":@[@0,@0,@300,@200]}]}];
    assert(!controller->twins.count && [controller->desktopFocus[@"id"] isEqual:@3] && [controller->desktopFocus[@"pid"] isEqual:@5]);
    [controller receive:@{@"event":@"list", @"syncWindows":@NO, @"front":@4, @"focusPID":@7, @"rows":@[]}];
    assert(!controller->twins.count && [controller->desktopFocus[@"id"] isEqual:@4] && [controller->desktopFocus[@"pid"] isEqual:@7]);
    [controller receive:@{@"event":@"list", @"front":@0, @"rows":@[]}];
    assert(!controller->desktopFocus && !controller->twins.count);
    [controller toggleWindowSync:nil];
    assert(![controller preference:MWDisableWindowSync] && controller->syncWindows && controller->connected && [syncChanges isEqual:(@[@NO,@YES])]);
    [controller receive:@{@"event":@"hostStopped"}];
    assert(!controller->connected && !controller->waiting && !controller->nextTry && !controller->linkSession && !controller->hostSupportsVideo && !controller->hostPermissions);
    [controller toggleWindowSync:nil];
    assert([controller preference:MWDisableWindowSync] && !controller->syncWindows && syncChanges.count == 2);
    [controller toggleWindowSync:nil];
    assert(controller->syncWindows && ![controller preference:MWDisableWindowSync]);
}
static void homeNavigation(void) {
    // A Dock reopen must never initiate a connection, including after a stop.
    assert(controller->endpoint && [controller homeMode] == MWDisconnected);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:NO];
    assert(!controller->linkSession && !controller->waiting && !controller->foregroundConnect && [controller homeMode] == MWDisconnected);
    controller->nextTry = now() + 9;
    assert([controller homeMode] == MWRetrying);
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:YES];
    assert(!controller->linkSession && !controller->waiting && controller->nextTry);
    controller->nextTry = 0;
    controller->waiting = YES;
    assert([controller homeMode] == MWConnecting);
    controller->remoteLocked = YES;
    assert([controller homeMode] == MWLocked);
    controller->canViewLogin = YES;
    assert([controller homeMode] == MWCanViewLogin);
    controller->canViewLogin = controller->remoteLocked = controller->waiting = NO;
    controller->connected = YES;
    controller->linkSession = [TestLink new];
    Link *same = controller->linkSession;
    [controller applicationShouldHandleReopen:(id)app hasVisibleWindows:NO];
    assert(controller->linkSession == same && [controller homeMode] == MWDiscovering);
    controller->latestSeq = 1;
    assert([controller homeMode] == MWNoWindows);
    controller->syncWindows = NO;
    assert([controller homeMode] == MWNoDesktop);
    assert(![controller roundTrip:5]);
    [controller pingSent:5];
    [controller pongReceived:5.003];
    assert([controller roundTrip:6] && fabs(controller->heartbeat.rtt - 3.) < .001);
    assert(![controller roundTrip:10]);
    [controller pingSent:11];
    [controller pingSent:13];
    [controller pongReceived:13.01];
    assert(![controller roundTrip:13.02]);
    [controller pingSent:14];
    [controller pongReceived:14.005];
    assert([controller roundTrip:14.1]);
    [controller disconnect];
    assert(![controller roundTrip:14.2]);
    controller->endpoint = nil;
    assert([controller homeMode] == MWNeedsEndpoint);
}
static void backgroundDesktop(void) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    assert(!NSApp.active);
    active = controller->syncWindows = NO;
    controller->connected = YES;
    controller->endpoint = [[MWEndpoint alloc] initWithUser:@"studio" source:@"192.0.2.1" address:@"192.0.2.2"];
    status = [[MWConnectionPanel alloc] initWithTarget:controller];
    TestLink *stub = [TestLink new];
    controller->linkSession = stub;
    NSDictionary *catalog = @{@"event":@"list", @"seq":@1, @"syncWindows":@NO,
                               @"desktop":@{@"display":@1, @"rect":@[@0, @0, @2560, @1440]}};
    [controller receive:catalog];
    if ([controller preference:MWManualDesktop]) {
        assert([controller homeMode] == MWDesktopClosed && !stub.selection);
        [controller connect:nil];
    }
    Twin *first = [controller->desktopView desktopWindow];
    NSDictionary *request = stub.selection;
    uint32_t token = [request[@"token"] unsignedIntValue];
    assert(first.desktop && token && [request[@"mode"] intValue] == MWViewPreview);
    [controller displayStatus];
    NSButton *action = [status valueForKey:@"primary"];
    assert([controller homeMode] == MWDesktopStarting && !action.enabled);

    NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:18
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    memset(image.bitmapData, 255, image.bytesPerRow * image.pixelsHigh);
    NSData *preview = [image representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}];
    MWHeader h = {.kind=MWPreview, .wid=MWDesktopID, .epoch=token + 1};
    [controller preview:preview header:h];
    [controller position];
    assert(!first.ready && !first.visible && [controller homeMode] == MWDesktopStarting);
    h.epoch = token;
    [controller preview:preview header:h];
    [controller position];
    assert(first.ready && first.visible && [controller homeMode] == MWDesktopOpen);
    assert(action.enabled && [action.title isEqual:@"返回桌面"]);
    assert(!first.keyWindow && !NSApp.active && !first.changing && ![controller->desktopView desktopLive]);
    assert(!(first.styleMask & NSWindowStyleMaskFullScreen) && ![controller->desktopView desktopNeedsForeground]);
    assert(![controller->desktopView desktopReadyForInput:nil] && stub.selection == request);
    [controller receive:catalog];
    [controller position];
    assert(first == [controller->desktopView desktopWindow] && !first.keyWindow && stub.selection == request);
    NSMutableDictionary *paused = catalog.mutableCopy;
    paused[@"secureInput"] = @YES;
    [controller receive:paused];
    assert(controller.keyboardPaused && !controller->desktopFocus);
    NSView *notice = [first valueForKey:@"inputNotice"];
    assert(notice && notice.superview == first.contentView && ![notice hitTest:NSMakePoint(4, 4)]);
    assert(first.firstResponder == first.contentView);
    NSSize original = first.contentView.bounds.size;
    for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(320, 180)], [NSValue valueWithSize:original]]) {
        [first setContentSize:size.sizeValue];
        [first.contentView layoutSubtreeIfNeeded];
        assert(NSContainsRect(first.contentView.bounds, notice.frame) && NSHeight(notice.frame) >= 24);
        NSTextField *text = notice.subviews.lastObject;
        assert([text.stringValue containsString:@"键盘已暂停"] && NSWidth(text.frame) >= text.intrinsicContentSize.width - 1);
    }
    [controller receive:paused];
    assert([first valueForKey:@"inputNotice"] == notice);
    [controller receive:catalog];
    assert(!controller.keyboardPaused && !notice.superview && !first.contentView.accessibilityLabel.length);
    // A second display can have an identical display id, window id and token.
    TestController *other = [TestController new];
    other->connected = YES;
    other->syncWindows = NO;
    TestLink *peer = [TestLink new];
    other->linkSession = peer;
    [other receive:catalog];
    if ([other preference:MWManualDesktop])
        [other.desktopView showDesktop];
    Twin *second = other.desktopView.desktopWindow;
    assert(second && second != first && second.session == other && first.session == controller);
    assert([peer.selection[@"token"] unsignedIntValue] == token);
    assert(!second.ready);
    [other preview:preview header:h];
    [other position];
    assert(second.ready && second.visible && !second.keyWindow && !other.isSelected);
    [other disconnect];
    assert(!other.desktopView.desktopWindow && controller.desktopView.desktopWindow == first && first.ready);
    [first close];
    assert([controller homeMode] == MWDesktopClosed && [stub.selection[@"mode"] intValue] == MWViewOff);
    [controller receive:catalog];
    [controller preview:preview header:h];
    [controller position];
    assert(![controller->desktopView desktopWindow] && controller->connected && controller->linkSession == stub);
    [controller connect:nil];
    [controller preview:preview header:h];
    [controller position];
    assert([controller->desktopView desktopWindow] != first && ![controller->desktopView desktopWindow].ready && ![controller->desktopView desktopWindow].visible);
    [controller disconnect];
    assert(![controller->desktopView desktopWindow] && !controller->linkSession);
    [status close];
    status = nil;
    puts("OK: background desktop first frame, home action, no focus or input, close and stale previews.");
}

static TestMirror *attachMirror(Controller *session, TestLink *link) {
    session->waiting = YES;
    session->linkSession = link;
    session->laneEpoch = 3;
    session->latestSeq = 9;
    session->endpoint = [[MWEndpoint alloc] initWithUser:@"sample" source:@"192.0.2.1"
                                                address:session.isSelected ? @"192.0.2.2" : @"192.0.2.3"];
    [session receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"sc":@YES, @"ax":@YES, @"visibility":@YES,
                       @"windowSync":@YES, @"transfer":@(MWTransferText | MWTransferFiles), @"lockOnExit":@YES}];
    assert(session->connected && session->supportsVisibility);
    TestMirror *w = [TestMirror new];
    w.session = session;
    w.row = @{@"id":@7, @"pid":@9, @"ax":@YES};
    w.ready = w.keyWindow = w.currentFrame = YES;
    w.seen = session->live = now();
    session->front = @7;
    session->twins = [@{@7:w} mutableCopy];
    return w;
}

static void multiSession(void) {
    Controller *first = controller = [TestController new];
    Controller *second = [TestController new];
    active = YES;
    TestLink *a = [TestLink new], *b = [TestLink new];
    TestMirror *one = attachMirror(first, a), *two = attachMirror(second, b);
    assert(!first->sentBackground && second->sentBackground);
    assert([b.messages.lastObject[@"background"] isEqual:@YES]);
    assert(authorized((Twin *)one) && !authorized((Twin *)two));
    assert(![first command:(Twin *)two op:@"move" data:nil]);
    assert(command((Twin *)one, @"move", nil) && [a.messages.lastObject[@"op"] isEqual:@"move"]);
    first->secureInput = YES;
    NSUInteger count = a.messages.count;
    assert(![first command:(Twin *)one op:@"key" data:@{@"down":@YES}]);
    assert(![first command:(Twin *)one op:@"lang" data:@{@"lang":@"A"}]);
    assert(![first command:(Twin *)one op:@"menu" data:nil]);
    assert([first command:(Twin *)one op:@"down" data:nil]);
    assert(a.messages.count == count + 1 && [a.messages.lastObject[@"op"] isEqual:@"down"]);
    assert(!second.keyboardPaused);
    first->secureInput = NO;
    first->armed = (Twin *)one;
    // The real transfer toggle additionally requires an unlocked console.
    // Keep this isolation test deterministic on a headless CI runner.
    assert(first.transfers.selected && !second.transfers.selected && (first.transfers.available & MWTransferText));
    first.transfers.enabled = MWTransferText;
    assert(first.transfers.enabled == MWTransferText && !second.transfers.enabled);
    [second activateSession];
    assert(!first->armed && [a.messages[a.messages.count-2][@"op"] isEqual:@"release"]);
    assert([a.messages.lastObject[@"background"] isEqual:@YES]);
    assert(!first.transfers.selected && second.transfers.selected && !second.transfers.enabled);
    assert(!authorized((Twin *)one) && !authorized((Twin *)two));
    NSString *ticket = b.messages.lastObject[@"token"];
    assert(ticket.length == 36 && !second->sentBackground);
    [second receive:@{@"event":@"visibility", @"token":@"expired"}];
    assert(second->visibilityTicket);
    [second receive:@{@"event":@"visibility", @"token":ticket}];
    assert(!second->visibilityTicket && !authorized((Twin *)two));
    [second preview:nil header:(MWHeader){.wid=7,.epoch=9}];
    [second present:NULL header:(MWHeader){.kind=MWVideo,.wid=7,.epoch=3}];
    assert(!two.frames);
    [second preview:nil header:(MWHeader){.wid=7,.epoch=10}];
    assert(two.frames == 1 && authorized((Twin *)two) && !authorized((Twin *)one));
    assert(command((Twin *)two, @"move", nil) && [b.messages.lastObject[@"op"] isEqual:@"move"]);
    [first linkFailed:@"Synthetic interruption"];
    assert(first->nextTry && !first->linkSession && second->linkSession == b && authorized((Twin *)two));
    [first disconnect];
    [second stop:nil];
    assert(!second->connected && !second->lockDeadline && ![b.messages.lastObject[@"op"] isEqual:@"lockAndDisconnect"]);

    // Losing selection closes the login viewer and cannot resume a countdown.
    int before = prepared;
    second->autoUnlock = [[TestOption alloc] initWithDefaults:nil keychain:NULL];
    second->linkSession = [TestLink new];
    second->waiting = second->foregroundConnect = YES;
    [second receive:@{@"event":@"hello", @"v":@(MWProtocolVersion), @"locked":@YES, @"holding":@YES,
                      @"sc":@YES, @"ax":@YES, @"loginVideo":@YES, @"loginView":@YES, @"unlockAccount":@"sample"}];
    assert(second->loginWindow && prepared == before+1);
    [first activateSession];
    assert(!second->loginWindow && !second->foregroundConnect && second->remoteLocked);
    [second viewLogin:nil];
    assert(!second->loginWindow);
    [second activateSession];
    [second viewLogin:nil];
    assert(second->loginWindow && prepared == before+1);
    [second disconnect];

    // Only an explicit user disconnect on the opted-in session can request a lock.
    [second.defaults setBool:YES forKey:MWLockWhenClosing];
    TestLink *opted = [TestLink new];
    attachMirror(second, opted);
    [second stop:nil];
    [second stop:nil];
    assert(second->lockDeadline && opted.messages.count == 1 && [opted.messages.firstObject[@"op"] isEqual:@"lockAndDisconnect"]);
    [second receive:@{@"event":@"lockResult", @"locked":@YES}];
    assert(!second->connected && !second->lockDeadline && !second->nextTry);
    attachMirror(second, opted);
    localLock = YES;
    [second tick];
    localLock = NO;
    assert(!second->connected && second->paused && opted.messages.count == 1);
    controller = [TestController new];
    puts("OK: concurrent peers with identical window ids, stale frames, focus, transfers, lock and isolated reconnect.");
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
        loginThumbnail();
        windowSync();
        homeNavigation();
        multiSession();
        windows();
        if ([NSUserDefaults.standardUserDefaults boolForKey:@"TestDesktopAppKit"])
            backgroundDesktop();
        puts("OK: lock viewer, recovery, desktop-only focus, window sync and mirror shape transitions.");
    }
}
