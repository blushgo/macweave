// Real host dispatch and gesture state. Replace OS queries and both event
// sinks so no window, input method or live user session is manipulated.
#import "SecurePointer.h"
#import "DesktopSource.h"
#import "VideoSize.h"
#import "Language.h"
#import "Candidates.h"
#include <assert.h>

BOOL MWDesktopAllowed = YES, MWAudioAllowed;
NSSet *MWExclusions;
static BOOL secure = YES, locked, blocked, trusted = YES, capture = YES, changeOnHover;
static MWPointerTarget target = {42, 19};
static int downs, ups, drags, scrolls, moves, cancelled, keys, languages;
static CGRect screen;
static void post(CGEventTapLocation tap, CGEventRef event) {
    assert(!locked && trusted && capture);
    if (secure)
        assert(!CGEventGetFlags(event));
    switch (CGEventGetType(event)) {
        case kCGEventLeftMouseDown: case kCGEventRightMouseDown: downs++; break;
        case kCGEventLeftMouseUp: case kCGEventRightMouseUp: ups++; break;
        case kCGEventMouseMoved:
            if (changeOnHover)
                target.window++;
            moves++;
            break;
        case kCGEventLeftMouseDragged: drags++; break;
        case kCGEventScrollWheel: scrolls++; break;
        default: assert(0);
    }
}
static void direct(pid_t pid, CGEventRef event) {
    assert(pid == 42 && !locked);
    if (CGEventGetType(event) == kCGEventLeftMouseUp) {
        assert(!CGRectContainsPoint(screen, CGEventGetLocation(event)));
        cancelled++;
    } else
        keys++;
}
void stopCandidates(void) {}
void candidatesAfterKey(pid_t pid, unsigned parent) { assert(0); }
NSString *chooseCandidate(NSDictionary *d, pid_t p, unsigned w) { abort(); }
NSString *performMenu(NSDictionary *d, pid_t p, CGWindowID w) { abort(); }
NSString *toggleRemote(pid_t p, CGWindowID n, id w, BOOL full) { abort(); }
NSDictionary *lights(id w) { abort(); }
void sendDesktopPreview(SCContentFilter *f, CGSize s, uint32_t token) { abort(); }
#define CGEventPost post
#define CGEventPostToPid direct
#define CGDisplayBounds(i) screen
#define CGDisplayIsActive(i) YES
#define CGMainDisplayID() 17
#define AXIsProcessTrusted() trusted
#define CGPreflightScreenCaptureAccess() capture
#define MWProtectedApplication(app) blocked
#define IsSecureEventInputEnabled() secure
#define isLocked() locked
#define MWVerifiedPointerTarget(point,mirror) target
#define active() 42
#define axOwned(w,p) ((p)==42)
#define wid(w) ((void)(w), 19)
#define box(w) screen
#define targetFocused(p,i) (!secure && !locked)
#define language() @"A"
#define selectLang(lang) (++languages,YES)
#import "../Sources/Host/Input.m"
#import "../Sources/Host/DesktopSource.m"

static NSDictionary *event(NSString *op) {
    return @{@"op":op, @"x":@.5, @"y":@.5, @"id":@19, @"pid":@42, @"down":@YES, @"lang":@"P"};
}
static MWDesktopSource *desktop;
static void sendEvent(NSDictionary *d, int token) {
    [desktop input:@{@"event":d, @"display":@17, @"token":@(token)} focused:@19
               row:@{@"pid":@42, @"display":@17, @"ax":@YES} window:@YES];
}
static void sendOp(NSString *op) {
    sendEvent(event(op), 5);
}

int main(void) {
    @autoreleasepool {
        screen = CGRectMake(0, 0, 2560, 1440);
        desktop = [MWDesktopSource new];
        [desktop setValue:[NSObject new] forKey:@"filter"];
        [desktop setValue:@17 forKey:@"display"];
        [desktop setValue:[NSValue valueWithRect:screen] forKey:@"bounds"];
        [desktop setValue:@5 forKey:@"token"];
        [desktop setValue:@(MWViewLive) forKey:@"mode"];
        assert(MWPlainElement(@"AXButton", nil, NO));
        assert(!MWPlainElement(@"AXGroup", nil, YES));
        assert(!MWPlainElement(@"AXTextField", nil, NO));
        assert(!MWPlainElement(@"AXGroup", @"AXSecureTextField", NO));
        assert(!MWPlainElement(@"AXSheet", nil, NO));
        assert(!MWPlainElement(@"AXWindow", @"AXDialog", NO));
        assert(!MWPlainElement(nil, nil, NO));
        for (NSString *op in @[@"lang", @"key", @"menu", @"candidateClick", @"activate", @"bogus"]) {
            sendOp(op);
            assert(![operate(event(op), @YES) isEqual:@"ok"]);
        }
        assert(!keys && !languages && !moves && !downs);
        for (int i = 0; i < 3; i++) {
            sendOp(@"down");
            sendOp(@"drag");
            sendOp(@"up");
        }
        sendOp(@"scroll");
        assert(downs == 3 && ups == 3 && drags == 3 && moves == 3 && scrolls == 1);
        // Stale tokens cannot cancel a newer gesture. A window change can.
        sendOp(@"down");
        sendEvent(event(@"up"), 4);
        assert(pressed == 0);
        target.window++;
        sendOp(@"up");
        assert(cancelled == 1 && pressed == -1 && ups == 3);
        assert(![operate(event(@"down"), @YES) isEqual:@"ok"]);
        target.window = 19;
        changeOnHover = YES;
        sendOp(@"down");
        assert(pressed == -1 && downs == 4);
        changeOnHover = NO;
        target.window = 0;
        sendOp(@"down");
        sendOp(@"scroll");
        target.window = 19;
        NSMutableDictionary *modified = event(@"down").mutableCopy;
        modified[@"flags"] = @(kCGEventFlagMaskCommand);
        sendEvent(modified, 5);
        modified[@"flags"] = @0;
        modified[@"x"] = @(-1);
        sendEvent(modified, 5);
        assert(downs == 4 && scrolls == 1);
        BOOL *denials[] = {&blocked, &locked};
        for (unsigned i = 0; i < 2; i++) {
            BOOL *flag = denials[i];
            sendOp(@"down");
            *flag = YES;
            sendOp(@"up");
            sendOp(@"down");
            assert(pressed == -1);
            *flag = NO;
        }
        trusted = NO;
        sendOp(@"down");
        trusted = YES;
        capture = NO;
        sendOp(@"down");
        capture = YES;
        assert(downs == 6 && ups == 3 && cancelled == 2);
        assert([operate(event(@"down"), @YES) isEqual:@"ok"]);
        secure = NO;
        assert([operate(event(@"up"), @YES) isEqual:@"ok"]);
        assert(downs == 7 && ups == 4 && !guarded.window);
        sendOp(@"key");
        sendOp(@"lang");
        assert(keys == 1 && languages == 1);
        puts("OK: secure pointer routing, focus changes, lock, permissions and keyboard recovery.");
    }
}
