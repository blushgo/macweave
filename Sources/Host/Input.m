#import "Desktop.h"
#import "Access.h"
#import "Input.h"
#import "Menu.h"
#import "Displays.h"
#import "Language.h"
#import "Candidates.h"
#import "SecurePointer.h"
static MWPointerTarget guarded;
static pid_t pointerOwner;
static unsigned pointerWindow;
static CGPoint lastPoint;
static int pressed = -1;
static NSString *priorLanguage;
static NSString *appliedLanguage;
static NSMutableDictionary<NSNumber *, NSNumber *> *held;
static void mouse(pid_t owner, CGPoint g, int b, CGEventType type, NSDictionary *d, BOOL verified) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, g, b);
    if (!e)
        return;
    CGEventSetFlags(e, [d[@"flags"] unsignedLongLongValue]);
    CGEventSetIntegerValueField(e, kCGMouseEventClickState, MAX(1, MIN(3, [d[@"clicks"] intValue])));
    // NSButton tracking requires WindowServer mouse routing. Input reaching
    // this path has passed a process, focused window and AX hit test.
    if (isLocked() || (!verified && IsSecureEventInputEnabled())) {
        CFRelease(e);
        return;
    }
    if (!owner || pointerWindow == MWDesktopID || owner == active())
        CGEventPost(kCGHIDEventTap, e);
    else if (owner && (type == kCGEventLeftMouseUp || type == kCGEventRightMouseUp))
        CGEventPostToPid(owner, e);
    CFRelease(e);
}
static void key(pid_t p, int code, BOOL down, uint64_t flags, BOOL repeatKey) {
    if (isLocked() || (down && IsSecureEventInputEnabled()))
        return;
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    if (!e)
        return;
    CGEventSetFlags(e, flags);
    if (repeatKey)
        CGEventSetIntegerValueField(e, kCGKeyboardEventAutorepeat, 1);
    CGEventPostToPid(p, e);
    CFRelease(e);
}
void releaseHeldKeys(void) {
    for (NSNumber *n in held) {
        pid_t owner = (pid_t)(held[n].unsignedLongLongValue >> 32);
        key(owner, n.intValue, NO, 0, NO);
    }
    [held removeAllObjects];
}
// A lost target must not receive a release at the new pointer location.
// End tracking on the original process only, outside its clickable area.
void cancelPointer(void) {
    if (pressed >= 0 && pointerOwner > 1 && !isLocked() && AXIsProcessTrusted() &&
        CGPreflightScreenCaptureAccess()) {
        CGEventType type = pressed ? kCGEventRightMouseUp : kCGEventLeftMouseUp;
        CGEventRef e = CGEventCreateMouseEvent(NULL, type, CGPointMake(-100000, -100000), pressed);
        if (e) {
            CGEventSetFlags(e, 0);
            CGEventSetIntegerValueField(e, kCGMouseEventClickState, 0);
            CGEventPostToPid(pointerOwner, e);
            CFRelease(e);
        }
    }
    guarded = (MWPointerTarget){0};
    pressed = -1;
    pointerOwner = pointerWindow = 0;
}
void releaseInput(void) {
    stopCandidates();
    if (guarded.window || IsSecureEventInputEnabled())
        cancelPointer();
    else if (pressed >= 0 && pointerOwner > 0)
        mouse(pointerOwner, lastPoint, pressed, pressed ? kCGEventRightMouseUp : kCGEventLeftMouseUp, @{}, NO);
    pressed = -1;
    pointerOwner = 0;
    pointerWindow = 0;
    releaseHeldKeys();
    if (priorLanguage && !IsSecureEventInputEnabled() && [language() isEqual:appliedLanguage] && !isLocked())
        selectLang(priorLanguage);
    priorLanguage = nil;
    appliedLanguage = nil;
}
static BOOL sameHit(pid_t p, unsigned i, CGPoint g) {
    AXUIElementRef system = AXUIElementCreateSystemWide(), element = NULL;
    AXError err = AXUIElementCopyElementAtPosition(system, g.x, g.y, &element);
    CFRelease(system);
    if (err || !element)
        return NO;
    pid_t actual = 0;
    AXUIElementGetPid(element, &actual);
    id e = CFBridgingRelease(element);
    unsigned hit = wid(e);
    return p == actual && (hit ? hit : wid(av(e, @"AXWindow"))) == i;
}
// Only this route is available to a pointer during secure input. A
// gesture stays bound to its original owner even if secure input ends.
static BOOL checkedPointer(NSDictionary *d, CGRect bounds, MWPointerTarget mirror) {
    NSString *op = d[@"op"];
    if (!MWPointerOperation(op))
        return NO;
    BOOL up = [op isEqual:@"up"], drag = [op isEqual:@"drag"], down = [op isEqual:@"down"];
    int b = [d[@"button"] intValue] ? 1 : 0;
    if (down && guarded.window && pointerWindow == (mirror.window ?: MWDesktopID))
        cancelPointer();
    if (up || drag) {
        if (pressed != b || pointerWindow != (mirror.window ?: MWDesktopID))
            return NO;
    } else if (pressed >= 0)
        return NO;
    CGPoint point;
    MWPointerTarget hit = {0};
    if (MWScreenPoint(d, bounds, &point) && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() &&
        !isLocked() && !([d[@"flags"] unsignedLongLongValue] &
                         (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
                          kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn)))
        hit = MWVerifiedPointerTarget(point, mirror.window != 0);
    if (!hit.window || (mirror.window && !MWSamePointerTarget(hit, mirror)) ||
        ((up || drag) && !MWSamePointerTarget(hit, guarded))) {
        if (up || drag)
            cancelPointer();
        return NO;
    }
    if ([op isEqual:@"scroll"]) {
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2,
                                                     [d[@"dy"] intValue], [d[@"dx"] intValue]);
        if (!e)
            return NO;
        CGEventSetLocation(e, point);
        CGEventSetFlags(e, 0);
        if (!isLocked())
            CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        return YES;
    }
    if (down) {
        mouse(mirror.pid, point, b, kCGEventMouseMoved, @{}, YES);
        // Hover can open a different surface at the same coordinate.
        if (!MWSamePointerTarget(hit, MWVerifiedPointerTarget(point, mirror.window != 0)) ||
            !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() || isLocked())
            return NO;
        guarded = hit;
        pointerOwner = hit.pid;
        pointerWindow = mirror.window ?: MWDesktopID;
        pressed = b;
    }
    lastPoint = point;
    CGEventType type = down ? (b ? kCGEventRightMouseDown : kCGEventLeftMouseDown)
                       : up ? (b ? kCGEventRightMouseUp : kCGEventLeftMouseUp)
                       : drag ? (b ? kCGEventRightMouseDragged : kCGEventLeftMouseDragged)
                              : kCGEventMouseMoved;
    mouse(mirror.pid, point, b, type, @{@"clicks":d[@"clicks"] ?: @1}, YES);
    if (up) {
        guarded = (MWPointerTarget){0};
        pressed = -1;
        pointerOwner = pointerWindow = 0;
    }
    return YES;
}
static NSString *input(NSDictionary *d, id w, pid_t p, unsigned i) {
    NSString *t = d[@"op"];
    if ([t isEqual:@"lang"]) {
        NSString *lang = d[@"lang"];
        if (![@[ @"P", @"A" ] containsObject:lang])
            return @"unsupported";
        if (![lang isEqual:@"P"])
            stopCandidates();
        if (!priorLanguage)
            priorLanguage = language();
        if (!IsSecureEventInputEnabled() && selectLang(lang)) {
            appliedLanguage = lang;
            return @"ok";
        }
        return @"unsupported";
    }
    if ([t isEqual:@"key"]) {
        int keyCode = [d[@"code"] intValue];
        if (keyCode < 0 || keyCode > 126)
            return @"invalid";
        if (!held)
            held = [NSMutableDictionary dictionary];
        BOOL down = [d[@"down"] boolValue];
        NSNumber *owner = MWKeyOwner(p, i);
        if (!MWKeyTransition(held[@(keyCode)], owner, down, [d[@"repeat"] boolValue]))
            return @"stale";
        if (down)
            held[@(keyCode)] = owner;
        else
            [held removeObjectForKey:@(keyCode)];
        uint64_t flags = [d[@"flags"] unsignedLongLongValue];
        key(p, keyCode, down, flags, [d[@"repeat"] boolValue]);
        if (down && [appliedLanguage isEqual:@"P"] && !(flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl)))
            candidatesAfterKey(p, i);
        return @"ok";
    }
    CGRect r = box(w);
    double x = [d[@"x"] doubleValue], y = [d[@"y"] doubleValue];
    if (!isfinite(x) || !isfinite(y) || x < 0 || x >= 1 || y < 0 || y >= 1 || !goodRect(r))
        return @"invalid";
    CGPoint g = CGPointMake(r.origin.x + x * r.size.width, r.origin.y + y * r.size.height);
    if ([t isEqual:@"scroll"]) {
        if (!sameHit(p, i, g))
            return @"occluded";
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, [d[@"dy"] intValue],
                                                     [d[@"dx"] intValue]);
        if (!e)
            return @"invalid";
        CGEventSetLocation(e, g);
        CGEventSetFlags(e, [d[@"flags"] unsignedLongLongValue]);
        if (targetFocused(p, i))
            CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        return @"ok";
    }
    BOOL down = [t isEqual:@"down"], up = [t isEqual:@"up"], drag = [t isEqual:@"drag"], move = [t isEqual:@"move"];
    if (!(down || up || move || drag))
        return @"invalid";
    int b = [d[@"button"] intValue] ? 1 : 0;
    if ((up || drag) && (pointerOwner != p || pointerWindow != i || pressed != b))
        return @"stale";
    if (move && !sameHit(p, i, g))
        return @"occluded";
    if (down) {
        if (pressed >= 0)
            return @"busy";
        if (!sameHit(p, i, g) || !targetFocused(p, i))
            return @"occluded";
        mouse(p, g, b, kCGEventMouseMoved, d, NO);
        if (!targetFocused(p, i) || !sameHit(p, i, g))
            return @"changed";
        pointerOwner = p;
        pointerWindow = i;
        pressed = b;
    }
    if (move && pressed >= 0)
        return @"stale";
    if (up)
        pressed = -1;
    lastPoint = g;
    CGEventType type = move   ? kCGEventMouseMoved
                       : down ? (b ? kCGEventRightMouseDown : kCGEventLeftMouseDown)
                       : up   ? (b ? kCGEventRightMouseUp : kCGEventLeftMouseUp)
                              : (b ? kCGEventRightMouseDragged : kCGEventLeftMouseDragged);
    mouse(p, g, b, type, d, NO);
    return @"ok";
}
NSString *operate(NSDictionary *d, id w) {
    NSString *t = d[@"op"];
    pid_t p = [d[@"pid"] intValue];
    unsigned i = [d[@"id"] unsignedIntValue];
    if (!i || !axOwned(w, p) || wid(w) != i || isLocked() || !AXIsProcessTrusted()) {
        if (i && pointerWindow == i && pointerOwner == p && MWPointerOperation(t))
            cancelPointer();
        return @"missing";
    }
    if (IsSecureEventInputEnabled() || (guarded.window && MWPointerOperation(t))) {
        if (!MWPointerOperation(t))
            return @"missing";
        return checkedPointer(d, box(w), (MWPointerTarget){p, i}) ? @"ok" : @"occluded";
    }
    if ([t isEqual:@"activate"] || [t isEqual:@"restore"]) {
        if ([t isEqual:@"restore"] && [av(w, @"AXMinimized") boolValue])
            setAX(w, @"AXMinimized", @NO);
        if (!targetFocused(p, i)) {
            releaseInput();
            [[NSRunningApplication runningApplicationWithProcessIdentifier:p]
                activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            act(w, @"AXRaise");
            if (!sheet(w))
                setAX(w, @"AXMain", @YES);
        }
        return @"ok";
    }
    if (!targetFocused(p, i)) {
        if (pressed >= 0 && pointerWindow == i && [t isEqual:@"up"])
            releaseInput();
        return @"focus";
    }
    if ([t isEqual:@"candidateClick"])
        return pressed < 0 ? chooseCandidate(d, p, i) : @"busy";
    BOOL fs = [av(w, @"AXFullScreen") boolValue];
    if ([t isEqual:@"menu"])
        return performMenu(d, p, i);
    if ([t isEqual:@"full"]) {
        if (sheet(w))
            return @"modal";
        return toggleRemote(p, i, w, [d[@"value"] boolValue]);
    }
    if ([t isEqual:@"button"]) {
        NSString *color = d[@"color"];
        if (!color || ![@[ @"red", @"yellow", @"green" ] containsObject:color] || sheet(w) || fs ||
            ![lights(w)[color] isEqual:d[@"bounds"]])
            return @"changed";
        if ([color isEqual:@"green"])
            return toggleRemote(p, i, w, YES);
        id b = av(w, [color isEqual:@"red"] ? @"AXCloseButton" : @"AXMinimizeButton");
        if (![av(b, @"AXEnabled") boolValue] || !targetFocused(p, i))
            return @"disabled";
        return act(b, @"AXPress") == kAXErrorSuccess ? @"ok" : @"failed";
    }
    if ([t isEqual:@"place"]) {
        if (fs || sheet(w))
            return @"modal";
        CGRect r = unpack(d[@"rect"]);
        CGRect screen = CGDisplayBounds([d[@"display"] unsignedIntValue]);
        if (!goodRect(r) || CGRectIsEmpty(screen) || !CGRectIntersectsRect(screen, box(w)))
            return @"bounds";
        r.origin.x += screen.origin.x;
        r.origin.y += screen.origin.y;
        if (!CGRectIntersectsRect(r, CGRectInset(screen, 12, 12)))
            return @"bounds";
        if (!CGSizeEqualToSize(box(w).size, r.size))
            setAX(w, @"AXSize", CFBridgingRelease(AXValueCreate(kAXValueCGSizeType, &r.size)));
        if (!targetFocused(p, i))
            return @"focus";
        if (!CGPointEqualToPoint(box(w).origin, r.origin))
            setAX(w, @"AXPosition", CFBridgingRelease(AXValueCreate(kAXValueCGPointType, &r.origin)));
        return @"ok";
    }
    return input(d, w, p, i);
}
static pid_t desktopHit(CGPoint point) {
    AXUIElementRef sys = AXUIElementCreateSystemWide(), hit = NULL;
    AXError err = AXUIElementCopyElementAtPosition(sys, point.x, point.y, &hit);
    CFRelease(sys);
    if (err || !hit)
        return NO;
    pid_t pid = -1;
    AXUIElementGetPid(hit, &pid);
    CFRelease(hit);
    NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!a || a.terminated || pid <= 1)
        return 0;
    BOOL system = [@[ @"com.apple.dock", @"com.apple.controlcenter", @"com.apple.systemuiserver" ]
                     containsObject:a.bundleIdentifier];
    return eligible(a) || system ? pid : 0;
}

// Desktop mouse events use WindowServer routing. The catalog has already
// verified the live desktop token, main display and session permissions.
void desktopPointer(NSDictionary *event, CGRect bounds) {
    if (IsSecureEventInputEnabled() || guarded.window) {
        checkedPointer(event, bounds, (MWPointerTarget){0});
        return;
    }
    CGPoint g;
    if (!MWScreenPoint(event, bounds, &g) || isLocked())
        return;
    NSString *op = event[@"op"];
    BOOL down = [op isEqual:@"down"], up = [op isEqual:@"up"], drag = [op isEqual:@"drag"];
    int b = [event[@"button"] intValue] ? 1 : 0;
    if (up || drag) {
        if (pressed != b || pointerWindow != MWDesktopID)
            return;
    } else {
        if (pressed >= 0)
            return;
        if ([op isEqual:@"move"]) {
            mouse(0, g, 0, kCGEventMouseMoved, event, NO);
            return;
        }
        pid_t hit = desktopHit(g);
        if (!hit || IsSecureEventInputEnabled())
            return;
        if ([op isEqual:@"scroll"]) {
            CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, [event[@"dy"] intValue],
                                                         [event[@"dx"] intValue]);
            if (e) {
                CGEventSetLocation(e, g);
                CGEventSetFlags(e, [event[@"flags"] unsignedLongLongValue]);
                if (!isLocked() && !IsSecureEventInputEnabled())
                    CGEventPost(kCGHIDEventTap, e);
                CFRelease(e);
            }
            return;
        }
        if (!down)
            return;
        mouse(0, g, 0, kCGEventMouseMoved, event, NO);
        if (IsSecureEventInputEnabled() || isLocked())
            return;
        pointerOwner = hit;
        pointerWindow = MWDesktopID;
        pressed = b;
    }
    lastPoint = g;
    if (up)
        pressed = -1;
    CGEventType type = down ? (b ? kCGEventRightMouseDown : kCGEventLeftMouseDown)
                       : up ? (b ? kCGEventRightMouseUp : kCGEventLeftMouseUp)
                            : (b ? kCGEventRightMouseDragged : kCGEventLeftMouseDragged);
    mouse(0, g, b, type, event, NO);
    if (up) {
        pointerWindow = 0;
        pointerOwner = 0;
    }
}
