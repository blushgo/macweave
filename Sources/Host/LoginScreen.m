#import "LoginScreen.h"
#import "Login.h"
#import "Platform.h"
#import <Carbon/Carbon.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <unistd.h>

// The lock viewer exits after authentication. The replacement Host owns a
// short, non-renewable display assertion while the first mirrors populate.
static IOPMAssertionID handoff = kIOPMNullAssertionID;
void MWBeginUnlockHandoff(void) {
    if (handoff == kIOPMNullAssertionID)
        IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleDisplaySleep,
            CFSTR("MacWeave unlock handoff"), NULL, NULL, NULL, 20,
            kIOPMAssertionTimeoutActionTurnOff, &handoff);
}
void MWEndUnlockHandoff(void) {
    if (handoff != kIOPMNullAssertionID)
        IOPMAssertionRelease(handoff);
    handoff = kIOPMNullAssertionID;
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

// Reject solid placeholder frames, including protected content returned as black.
static BOOL hasContent(CGImageRef image) {
    uint8_t pixels[96 * 54] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(pixels, 96, 54, 8, 96, space, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(space);
    if (!c)
        return NO;
    CGContextDrawImage(c, CGRectMake(0, 0, 96, 54), image);
    CGContextRelease(c);
    int low = 255, high = 0;
    for (size_t i = 0; i < sizeof pixels; i++) {
        low = MIN(low, pixels[i]);
        high = MAX(high, pixels[i]);
    }
    return high - low >= 16;
}

void MWCaptureLogin(void (^reply)(NSString *, NSData *, pid_t)) {
    pid_t owner = MWLoginOwner();
    CGDirectDisplayID screen = CGMainDisplayID();
    if (!owner || !CGDisplayIsActive(screen)) {
        reply(owner ? @"asleep" : @"focus", nil, 0);
        return;
    }
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            SCDisplay *main = nil;
            SCRunningApplication *login = nil;
            for (SCDisplay *d in content.displays)
                if (d.displayID == screen)
                    main = d;
            for (SCRunningApplication *app in content.applications)
                if (app.processID == owner && [app.bundleIdentifier isEqual:@"com.apple.loginwindow"])
                    login = app;
            if (!main || !login || !goodRect(main.frame) || owner != MWLoginOwner()) {
                reply(!content ? @"catalog" : !main ? @"display" : !login ? @"unshared" : @"changed", nil, 0);
                return;
            }
            // Use an inclusion filter, never a whole display or a saved desktop frame.
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:main
                                                       includingApplications:@[ login ] exceptingWindows:@[]];
            filter.includeMenuBar = NO;
            SCStreamConfiguration *options = [SCStreamConfiguration new];
            CGFloat scale = MIN(1440.0 / main.frame.size.width, 900.0 / main.frame.size.height);
            options.width = MAX(1, round(main.frame.size.width * scale));
            options.height = MAX(1, round(main.frame.size.height * scale));
            options.showsCursor = NO;
            [SCScreenshotManager captureImageWithFilter:filter configuration:options
                completionHandler:^(CGImageRef image, NSError *failure) {
                    if (owner != MWLoginOwner() || screen != CGMainDisplayID() || !CGDisplayIsActive(screen)) {
                        reply(@"changed", nil, 0);
                        return;
                    }
                    if (!image || failure || !hasContent(image)) {
                        reply(failure || !image ? @"capture" : @"blank", nil, 0);
                        return;
                    }
                    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
                    NSData *jpeg = [rep representationUsingType:NSBitmapImageFileTypeJPEG
                                                      properties:@{NSImageCompressionFactor : @.85}];
                    reply(jpeg.length ? @"image" : @"capture", jpeg, owner);
                }];
        }];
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
    BOOL capturing, submitted;
}

- (void)invalidate {
    ticket = previous = nil;
    issued = prior = 0;
    owner = 0;
}

- (BOOL)allowsKeys {
    return MWLoginTarget(owner, MWLoginOwner(), screen, CGMainDisplayID(), IsSecureEventInputEnabled(),
                         CGDisplayIsActive(screen) && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess());
}

- (void)handle:(NSDictionary *)d reply:(void (^)(NSDictionary *))reply {
    NSString *op = d[@"op"], *identifier = d[@"view"];
    if (!MWLoginUUID(identifier))
        return;
    if ([op isEqual:@"loginFrame"]) {
        if (capturing || now() - requested < .12)
            return;
        if (![view isEqual:identifier]) {
            [self invalidate];
            _submittedTicket = nil;
            view = identifier;
            IOPMAssertionID wake = kIOPMNullAssertionID;
            if (IOPMAssertionDeclareUserActivity(CFSTR("View locked Mac"), kIOPMUserActiveLocal, &wake) ==
                kIOReturnSuccess)
                IOPMAssertionRelease(wake);
        }
        requested = now();
        CGDirectDisplayID display = CGMainDisplayID();
        capturing = YES;
        __weak MWLoginScreen *weak = self;
        MWCaptureLogin(^(NSString *result, NSData *jpeg, pid_t target) {
            dispatch_async(dispatch_get_main_queue(), ^{
                MWLoginScreen *session = weak;
                if (!session)
                    return;
                session->capturing = NO;
                if (![session->view isEqual:identifier])
                    return;
                NSMutableDictionary *msg = [@{@"event":@"loginFrame", @"view":identifier, @"result":result} mutableCopy];
                if (jpeg.length && jpeg.length <= MWLoginJPEGMax && target > 1 && target == MWLoginOwner() &&
                    display == CGMainDisplayID() && MWLoginFresh(session->requested, now())) {
                    if (target != session->owner || display != session->screen)
                        [session invalidate];
                    session->owner = target;
                    session->screen = display;
                    session->previous = session->ticket;
                    session->prior = session->issued;
                    session->ticket = NSUUID.UUID.UUIDString;
                    session->issued = session->requested;
                    msg[@"jpeg"] = [jpeg base64EncodedStringWithOptions:0];
                    msg[@"ticket"] = session->ticket;
                    msg[@"keyboard"] = @([session allowsKeys]);
                    msg[@"autoInput"] = @([msg[@"keyboard"] boolValue] && !session->submitted && automaticLayout());
                } else {
                    [session invalidate];
                }
                reply(msg);
            });
        });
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
    if (![op isEqual:@"loginPress"] || !MWLoginKey(d[@"code"], d[@"flags"]))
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
        [self invalidate];
    }
}
@end
