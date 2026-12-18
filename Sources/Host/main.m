#import "Desktop.h"
#import "Access.h"
#import "Input.h"
#import "Displays.h"
#import "Outbox.h"
#import "Capture.h"
#import "Bridge.h"
#import "Catalog.h"
#import "Session.h"
#import "TransferServer.h"
#import "TransferPasteboard.h"
#import "Login.h"
#import "LoginScreen.h"
#import "HostSettings.h"
#import <dlfcn.h>

NSString *MWViewerLabel;
// A viewer label is for display only. Authentication belongs to SSH.
static NSString *viewerLabel(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] > 64 ||
        [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return nil;
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

// Optional on macOS. Do not synthesize global keyboard shortcuts or invoke
// shell commands if the session lock facility is missing.
typedef int (*MWLockFunction)(void);
#ifndef MWLockProvider
static MWLockFunction MWLockProvider(void) {
    static MWLockFunction lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *framework = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY);
        if (framework)
            lock = dlsym(framework, "SACLockScreenImmediate");
    });
    return lock;
}
#endif

NSSet<NSString *> *MWExclusions;
BOOL MWDesktopAllowed, MWAudioAllowed;
static MWTransferServer *transfers;
static NSUInteger sessionTransfers;
static NSUInteger transferPreferences(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    return ([prefs boolForKey:MWAllowText] ? MWTransferText : 0) |
           ([prefs boolForKey:MWAllowFiles] ? MWTransferFiles : 0);
}
static void loadPolicy(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    id saved = [prefs objectForKey:MWExcludedBundleIDs] ?: @"";
    NSArray *keys = MWParseExclusions(saved);
    MWExclusions = keys ? [NSSet setWithArray:keys] : nil;
    MWDesktopAllowed = keys && !keys.count && [prefs boolForKey:MWShareDesktop];
    MWAudioAllowed = keys && [prefs boolForKey:MWAllowAudio];
    sessionTransfers = transferPreferences();
}
static NSUInteger allowedTransfers(void) {
    return sessionTransfers & transferPreferences();
}

static int output = -1;
static dispatch_queue_t writer;
static atomic_int queued;
static atomic_bool ended;
static double heartbeat;
static _Atomic(MWSessionPhase) phase;
static BOOL canWait;
static BOOL allowLogin;
static double handoffDeadline;
static MWLoginScreen *loginScreen;
static BOOL loginEnabled(void) {
    return allowLogin && MWDesktopAllowed && [NSUserDefaults.standardUserDefaults boolForKey:MWAllowLogin];
}
BOOL congested(void) {
    return phase != MWStreaming || queued > 5 * 1024 * 1024 || ended;
}
typedef NS_ENUM(int, MWDelivery) { MWStatus, MWDesktopData, MWWindowData, MWLoginData };
static BOOL deliverable(MWDelivery kind) {
    return kind == MWStatus || (kind == MWDesktopData && phase == MWStreaming) ||
           (kind == MWWindowData && phase == MWStreaming && syncingWindows()) ||
           (kind == MWLoginData && phase == MWWaitingForUnlock);
}
static BOOL enqueueChecked(NSData *data, MWDelivery kind, BOOL (^valid)(void)) {
    if (ended || !deliverable(kind) || (kind != MWStatus && queued > 10 * 1024 * 1024) ||
        !data.length || output < 0)
        return NO;
    atomic_fetch_add(&queued, (int)data.length);
    dispatch_async(writer, ^{
        // Discard queued frames and catalog events when the screen locks.
        if (!ended && deliverable(kind) && (!valid || valid()) && !ioWrite(output, data.bytes, data.length))
            ended = YES;
        atomic_fetch_sub(&queued, (int)data.length);
    });
    return YES;
}
static BOOL enqueue(NSData *data, MWDelivery kind) {
    return enqueueChecked(data, kind, nil);
}
BOOL sendLoginVideo(NSData *data, BOOL (^valid)(void)) {
    return valid && queued <= 5 * 1024 * 1024 && enqueueChecked(data, MWLoginData, valid);
}
BOOL sendPacket(NSData *data) {
    if (data.length < sizeof(MWHeader))
        return NO;
    const MWHeader *h = data.bytes;
    return enqueue(data, h->kind != MWControl && h->wid != MWDesktopID ? MWWindowData : MWDesktopData);
}
void notifyClient(NSDictionary *d) {
    NSString *event = d[@"event"];
    BOOL mirror = [d[@"syncWindows"] isEqual:@YES] || [event isEqual:@"menus"] || [event isEqual:@"dockIcon"] ||
                  [event isEqual:@"candidates"] || [event isEqual:@"appAudio"];
    enqueue(message(d), mirror ? MWWindowData : MWDesktopData);
}
static void stopSharing(void) {
    handoffDeadline = 0;
    MWEndUnlockHandoff();
    transfers = nil;
    endCatalog();
    releaseInput();
    shutdownDisplays();
}
static void finish(void) {
    ended = YES;
    loginScreen = nil;
    stopSharing();
    [NSApp terminate:nil];
}
static void showHostStatus(void) {
    MWShowHostStatus(phase == MWWaitingForUnlock, syncingWindows(), MWDesktopAllowed, ^{
        if (phase != MWStreaming && phase != MWWaitingForUnlock)
            return;
        phase = MWRefused;
        loginScreen = nil;
        stopSharing();
        // Retire input and queued frames before asking the viewer to stop retries.
        enqueue(message(@{@"event":@"hostStopped"}), MWStatus);
        later(.4, ^{ finish(); });
    });
}
static void checkSession(void) {
    MWSessionPhase previous = phase;
    if (previous != MWStreaming && previous != MWWaitingForUnlock)
        return;
    MWSessionPhase next = checkScreen(previous, isLocked(), canWait);
    if (next == previous)
        return;
    phase = next;
    NSString *submitted = loginScreen.submittedTicket;
    loginScreen = nil;
    if (next == MWRefused) {
        finish();
    } else if (next == MWWaitingForUnlock) {
        stopSharing();
        showHostStatus();
        enqueue(message(@{@"event" : @"locked", @"loginView" : @(loginEnabled()),
                          @"loginPreview" : @(loginEnabled()),
                          @"loginVideo" : @(loginEnabled())}), MWStatus);
    } else {
        enqueue(message(submitted ? @{@"event":@"unlocked", @"submittedTicket":submitted} :
                                    @{@"event":@"unlocked"}), MWStatus);
        // The viewer closes this channel on receipt. Bound the wait if it stalls.
        later(3, ^{
            finish();
        });
    }
}
static void handle(NSDictionary *d) {
    NSString *op = d[@"op"];
    if (ended)
        return;
    if (phase == MWAwaitHello) {
        if (![op isEqual:@"hello"] || [d[@"v"] intValue] != MWProtocolVersion) {
            ended = YES;
            return;
        }
        BOOL sc = CGPreflightScreenCaptureAccess(), ax = AXIsProcessTrusted(), locked = isLocked();
        int lock = claimSession();
        canWait = [d[@"waitForUnlock"] isEqual:@YES];
        allowLogin = canWait && [d[@"loginView"] isEqual:@YES] && [d[@"loginVideo"] isEqual:@YES] &&
                     [NSUserDefaults.standardUserDefaults boolForKey:MWAllowLogin];
        MWViewerLabel = viewerLabel(d[@"viewer"]);
        phase = beginSession(sc && ax, lock < 0, locked, canWait);
        enqueue(message(@{
            @"event" : @"hello",
            @"v" : @(MWProtocolVersion),
            @"sc" : @(sc),
            @"ax" : @(ax),
            @"locked" : @(locked),
            @"busy" : @(lock < 0),
            @"transfer" : @(phase == MWStreaming ? allowedTransfers() : 0),
            @"windowSync" : @YES,
            @"videoSettings" : @YES,
            @"visibility" : @YES,
            @"lockOnExit" : @(phase == MWStreaming && loginEnabled() && MWLockProvider() != NULL),
            @"shareDesktop" : @(MWDesktopAllowed),
            @"allowAudio" : @(MWAudioAllowed),
            @"appAudio" : @(phase == MWStreaming && MWAudioAllowed),
            @"holding" : @(phase == MWWaitingForUnlock),
            @"unlockAccount" : loginEnabled() ? NSUserName() : @"",
            @"loginVideo" : @(loginEnabled()),
            @"loginPreview" : @(phase == MWWaitingForUnlock && loginEnabled()),
            @"loginView" : @(phase == MWWaitingForUnlock && loginEnabled())
        }), MWStatus);
        if (phase == MWRefused) {
            later(.3, ^{
                finish();
            });
            return;
        }
        heartbeat = now();
        if (phase == MWStreaming) {
            if (loginEnabled())
                handoffDeadline = now() + 3;
            startCatalog(!d[@"syncWindows"] || [d[@"syncWindows"] isEqual:@YES], d[@"profile"]);
        }
        showHostStatus();
        return;
    }
    if ([op isEqual:@"bye"]) {
        finish();
        return;
    }
    checkSession();
    if (phase != MWStreaming && phase != MWWaitingForUnlock)
        return;
    if ([op isEqual:@"lockAndDisconnect"]) {
        if (phase != MWStreaming)
            return;
        MWLockFunction lockNow = loginEnabled() ? MWLockProvider() : NULL;
        phase = MWRefused;
        stopSharing();
        if (lockNow && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess())
            lockNow();
        // A request is not proof. Report the actual session flag before closing.
        later(.8, ^{
            enqueue(message(@{@"event":@"lockResult", @"locked":@(isLocked())}), MWStatus);
            later(.4, ^{ finish(); });
        });
        return;
    }
    if ([op isEqual:@"unlockHandoff"]) {
        if (phase == MWStreaming && now() < handoffDeadline && loginEnabled() &&
            AXIsProcessTrusted() && CGPreflightScreenCaptureAccess())
            MWBeginUnlockHandoff();
        handoffDeadline = 0;
        return;
    }
    if ([op isEqual:@"ping"]) {
        heartbeat = now();
        if (queued < 1024 * 1024)
            enqueue(message(@{@"event" : @"pong"}), MWStatus);
        return;
    }
    if (MWLoginCommand(op)) {
        if (phase != MWWaitingForUnlock || !loginEnabled() || !AXIsProcessTrusted() ||
            !CGPreflightScreenCaptureAccess()) {
            loginScreen = nil;
            return;
        }
        if (!loginScreen && MWLoginRequest(op))
            loginScreen = [MWLoginScreen new];
        [loginScreen handle:d reply:^(NSDictionary *packet) {
            checkSession();
            if (phase == MWWaitingForUnlock && loginEnabled() && queued < 1024 * 1024)
                enqueue(message(packet), MWLoginData);
        }];
        return;
    }
    if (phase == MWStreaming && [op isEqual:@"transfer"]) {
        if (!transfers)
            transfers = [[MWTransferServer alloc] initWithHome:NSFileManager.defaultManager.homeDirectoryForCurrentUser
                                                          read:^{ return MWReadClipboard(); }
                                                         write:^BOOL(NSString *text) { return MWWriteClipboard(text); }];
        NSDictionary *reply = [transfers handle:d allowed:allowedTransfers() time:now()];
        if (reply)
            notifyClient(reply);
        return;
    }
    if (phase == MWStreaming) {
        BOOL previous = syncingWindows();
        request(d);
        if ([op isEqual:@"visibility"] && [d[@"background"] isEqual:@NO] &&
            [d[@"token"] isKindOfClass:NSString.class] && [d[@"token"] length] == 36)
            enqueue(message(@{@"event":@"visibility", @"token":d[@"token"]}), MWStatus);
        if (previous != syncingWindows())
            showHostStatus();
    }
}
static void run(NSString *token) {
    int input = sessionChannel(token, NO);
    output = sessionChannel(token, YES);
    if (input < 0 || output < 0)
        exit(70);
    writer = dispatch_queue_create("macweave.out", DISPATCH_QUEUE_SERIAL);
    heartbeat = now();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        while (!ended) {
            @autoreleasepool {
                MWHeader h = {0};
                if (!ioRead(input, &h, sizeof(h)) || !validHeader(h) || h.kind != MWControl ||
                    h.count > MWMaxCommandBytes)
                    break;
                NSMutableData *data = [NSMutableData dataWithLength:h.count];
                if (!ioRead(input, data.mutableBytes, h.count))
                    break;
                NSDictionary *msg = decodeMessage(data);
                if (![msg[@"op"] isKindOfClass:NSString.class])
                    break;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    handle(msg);
                });
            }
        }
        ended = YES;
    });
    repeat(.18, ^{
        [transfers expireAt:now()];
        if (ended || now() - heartbeat > 8)
            finish();
        else
            checkSession();
    });
    repeat(4, ^{
        if ((phase == MWStreaming || phase == MWWaitingForUnlock) &&
            (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess()))
            finish();
    });
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if (argc == 2 && !strcmp(argv[1], "--bridge"))
            return relay();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (argc != 3 || strcmp(argv[1], "--session")) {
            MWShowHostSettings();
            return 0;
        }
        id activity =
            [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                         reason:@"通过 SSH 同步窗口"];
        loadPolicy();
        run([NSString stringWithUTF8String:argv[2]]);
        [NSApp run];
        [NSProcessInfo.processInfo endActivity:activity];
        return 0;
    }
}
