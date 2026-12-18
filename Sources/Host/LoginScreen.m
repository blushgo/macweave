#import "LoginScreen.h"
#import "Login.h"
#import "Capture.h"
#import "VideoSize.h"
#import "Platform.h"
#import <Carbon/Carbon.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <unistd.h>

static IOPMAssertionID holdDisplay(CFStringRef reason) {
    IOPMAssertionID hold = kIOPMNullAssertionID;
    IOReturn result = IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleDisplaySleep,
        reason, NULL, NULL, NULL, 20, kIOPMAssertionTimeoutActionTurnOff, &hold);
    return result == kIOReturnSuccess ? hold : kIOPMNullAssertionID;
}
static void releaseDisplay(IOPMAssertionID *hold) {
    if (*hold != kIOPMNullAssertionID)
        IOPMAssertionRelease(*hold);
    *hold = kIOPMNullAssertionID;
}

// Releasing the last display assertion while waking can queue a dim request
// before the desktop Host exists. Protect the wake itself, once per viewer.
static IOPMAssertionID wakeLoginDisplay(void) {
    IOPMAssertionID hold = holdDisplay(CFSTR("MacWeave lock viewer"));
    if (hold == kIOPMNullAssertionID)
        return hold;
    IOPMAssertionID activity = kIOPMNullAssertionID;
    if (IOPMAssertionDeclareUserActivity(CFSTR("View locked Mac"), kIOPMUserActiveLocal, &activity) ==
        kIOReturnSuccess)
        IOPMAssertionRelease(activity);
    else
        releaseDisplay(&hold);
    return hold;
}

// After authentication the replacement Host owns a separate, bounded hold.
static IOPMAssertionID handoff = kIOPMNullAssertionID;
void MWBeginUnlockHandoff(void) {
    if (handoff == kIOPMNullAssertionID)
        handoff = holdDisplay(CFSTR("MacWeave unlock handoff"));
}
void MWEndUnlockHandoff(void) {
    releaseDisplay(&handoff);
}

pid_t MWLoginOwner(void) {
    NSDictionary *s = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    if (![s[@"CGSSessionScreenIsLocked"] isEqual:@YES] || ![s[@"kCGSSessionOnConsoleKey"] isEqual:@YES] ||
        ![s[@"kCGSSessionUserIDKey"] isEqual:@(getuid())])
        return 0;
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (app.terminated || ![app.bundleIdentifier isEqual:@"com.apple.loginwindow"] ||
        ![app.executableURL.path isEqual:@"/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"])
        return 0;
    return app.processIdentifier > 1 ? app.processIdentifier : 0;
}

// Physical keys are predictable only for the supported ANSI layouts.
static BOOL automaticLayout(void) {
    CGEventFlags flags = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    if (flags & (kCGEventFlagMaskAlphaShift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                 kCGEventFlagMaskCommand | kCGEventFlagMaskShift))
        return NO;
    TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
    if (!source)
        return NO;
    NSString *layout = (__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceID);
    BOOL supported = [layout isEqual:@"com.apple.keylayout.ABC"] || [layout isEqual:@"com.apple.keylayout.US"];
    CFRelease(source);
    return supported;
}

@implementation MWLoginScreen {
    NSString *view, *ticket, *previous;
    double issued, prior, requested;
    pid_t owner;
    CGDirectDisplayID screen;
    uint32_t epoch;
    BOOL capturing, submitted, checkingLease, preview;
    VideoLane *lane;
    IOPMAssertionID viewerHold;
}

- (void)dealloc {
    releaseDisplay(&viewerHold);
    [lane stop];
}

- (void)invalidate {
    releaseDisplay(&viewerHold);
    [lane stop];
    lane = nil;
    capturing = NO;
    ticket = previous = nil;
    issued = prior = 0;
    owner = 0;
}

- (BOOL)allowsKeys {
    return [lane loginReady] &&
           MWLoginTarget(owner, MWLoginOwner(), screen, CGMainDisplayID(), IsSecureEventInputEnabled(),
                         CGDisplayIsActive(screen) && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess());
}

// Each view gets one inclusion filter, one encoder and a short renewable lease.
// The filter never includes other applications, even during the unlock transition.
- (void)startVideo {
    pid_t target = MWLoginOwner();
    CGDirectDisplayID display = CGMainDisplayID();
    if (!target || !CGDisplayIsActive(display))
        return;
    capturing = YES;
    NSString *identifier = view;
    uint32_t generation = epoch;
    __weak MWLoginScreen *weak = self;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            SCDisplay *main = nil;
            SCRunningApplication *login = nil;
            for (SCDisplay *d in content.displays)
                if (d.displayID == display)
                    main = d;
            for (SCRunningApplication *app in content.applications)
                if (app.processID == target && [app.bundleIdentifier isEqual:@"com.apple.loginwindow"])
                    login = app;
            dispatch_async(dispatch_get_main_queue(), ^{
                MWLoginScreen *session = weak;
                if (!session || !session->capturing || session->epoch != generation ||
                    ![session->view isEqual:identifier])
                    return;
                session->capturing = NO;
                if (error || !main || !login || !goodRect(main.frame) || !MWLoginFresh(session->requested, now()))
                    return;
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:main
                                                           includingApplications:@[ login ] exceptingWindows:@[]];
                filter.includeMenuBar = NO;
                CGSize points = main.frame.size;
                CGFloat width = session->preview ? MWLoginPreviewWidth : MWLoginWidth;
                CGFloat height = session->preview ? MWLoginPreviewHeight : MWLoginHeight;
                CGFloat scale = MIN(width / points.width, height / points.height);
                VideoLane *video = [VideoLane new];
                BOOL ok = [video followLogin:filter size:MWCaptureSize(points, scale) epoch:generation
                                     preview:session->preview valid:^BOOL{
                    return target == MWLoginOwner() && display == CGMainDisplayID() && CGDisplayIsActive(display) &&
                           CGPreflightScreenCaptureAccess() && AXIsProcessTrusted() &&
                           [NSUserDefaults.standardUserDefaults boolForKey:MWAllowLogin];
                }];
                if (ok) {
                    session->owner = target;
                    session->screen = display;
                    session->lane = video;
                }
            });
        }];
}

- (void)checkLease {
    if (!view || !MWLoginFresh(requested, now())) {
        checkingLease = NO;
        [self invalidate];
        view = nil;
        return;
    }
    checkingLease = YES;
    __weak MWLoginScreen *weak = self;
    later(MWLoginLifetime, ^{ [weak checkLease]; });
}

- (void)handle:(NSDictionary *)d reply:(void (^)(NSDictionary *))reply {
    NSString *op = d[@"op"], *identifier = d[@"view"];
    if (!MWLoginUUID(identifier))
        return;
    if (MWLoginRequest(op)) {
        BOOL thumbnail = [op isEqual:@"loginPreview"];
        uint32_t generation = MWLoginEpoch(d[@"epoch"]);
        if (!generation || ([view isEqual:identifier] &&
                            (preview != thumbnail || epoch != generation || now() - requested < .12)))
            return;
        requested = now();
        if (![view isEqual:identifier]) {
            [self invalidate];
            view = identifier;
            preview = thumbnail;
            epoch = generation;
            if (!checkingLease)
                [self checkLease];
            if ([d[@"wake"] isEqual:@YES])
                viewerHold = wakeLoginDisplay();
        }
        NSMutableDictionary *msg = [@{@"event":op, @"view":view, @"epoch":@(epoch)} mutableCopy];
        BOOL valid = !lane || [lane renewLogin];
        uint32_t sequence = [lane loginSequence];
        if (!valid) {
            [self invalidate];
            msg[@"result"] = @"expired";
        } else if (sequence) {
            msg[@"sequence"] = @(sequence);
            msg[@"result"] = @"video";
            // Read-only views have no input tickets, even when secure input is ready.
            if (!preview) {
                previous = ticket;
                prior = issued;
                ticket = NSUUID.UUID.UUIDString;
                issued = requested;
                msg[@"ticket"] = ticket;
                msg[@"keyboard"] = @([self allowsKeys]);
                msg[@"autoInput"] = @([msg[@"keyboard"] boolValue] && !submitted && automaticLayout());
            }
        } else {
            if (!lane && !capturing)
                [self startVideo];
            msg[@"result"] = CGDisplayIsActive(CGMainDisplayID()) ? @"starting" : @"asleep";
        }
        reply(msg);
        return;
    }
    if (![view isEqual:identifier])
        return;
    if ([op isEqual:@"loginEnd"]) {
        _submittedTicket = nil;
        [self invalidate];
        view = nil;
        return;
    }
    if (preview || ![op isEqual:@"loginPress"] || !MWLoginKey(d[@"code"], d[@"flags"]))
        return;
    BOOL valid = MWLoginTicket(d[@"ticket"], ticket, issued, previous, prior, now());
    BOOL automatic = [d[@"automatic"] isEqual:@YES];
    if (!valid || ![self allowsKeys] || (automatic && (submitted || !automaticLayout()))) {
        _submittedTicket = nil;
        [self invalidate];
        reply(@{@"event":@"loginStopped", @"view":identifier});
        return;
    }
    // Only the system login process. Never redirect to the global event stream or a normal app.
    CGKeyCode key = [d[@"code"] unsignedShortValue];
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, key, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, key, false);
    BOOL delivered = down && up && [self allowsKeys];
    _submittedTicket = nil;
    if (delivered) {
        CGEventSetFlags(down, [d[@"flags"] unsignedIntValue]);
        CGEventSetFlags(up, [d[@"flags"] unsignedIntValue]);
        CGEventPostToPid(owner, down);
        CGEventPostToPid(owner, up);
        if (automatic && key == 36)
            _submittedTicket = [d[@"ticket"] copy];
    }
    if (down)
        CFRelease(down);
    if (up)
        CFRelease(up);
    if (!delivered || key == 36 || key == 76) {
        submitted = YES;
        ticket = previous = nil;
        issued = prior = 0;
    }
}
@end
