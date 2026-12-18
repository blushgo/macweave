#import "Desktop.h"
#import "Access.h"
#import "Language.h"
#import "Candidates.h"
static pid_t pointerOwner;
static unsigned pointerWindow;
static CGPoint lastPoint;
static int pressed = -1;
static NSString *priorLanguage;
static NSString *appliedLanguage;
static NSMutableDictionary<NSNumber *, NSNumber *> *held;
static void mouse(pid_t owner, CGPoint g, int b, CGEventType type, NSDictionary *d) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, g, b);
    if (!e)
        return;
    CGEventSetFlags(e, [d[@"flags"] unsignedLongLongValue]);
    CGEventSetIntegerValueField(e, kCGMouseEventClickState, MAX(1, MIN(3, [d[@"clicks"] intValue])));
    // NSButton tracking requires WindowServer mouse routing. Input reaching
    // this path has passed a process, focused window and AX hit test.
    if ((!owner || pointerWindow == MWDesktopID || owner == active()) && !isLocked())
        CGEventPost(kCGHIDEventTap, e);
    else if (owner && (type == kCGEventLeftMouseUp || type == kCGEventRightMouseUp))
        CGEventPostToPid(owner, e);
    CFRelease(e);
}
static void key(pid_t p, int code, BOOL down, uint64_t flags, BOOL repeatKey) {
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
void releaseInput(void) {
    stopCandidates();
    if (pressed >= 0 && pointerOwner > 0)
        mouse(pointerOwner, lastPoint, pressed, pressed ? kCGEventRightMouseUp : kCGEventLeftMouseUp, @{});
    pressed = -1;
    pointerOwner = 0;
    pointerWindow = 0;
    releaseHeldKeys();
    if (priorLanguage && [language() isEqual:appliedLanguage] && !isLocked())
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
        if (selectLang(lang)) {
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
        mouse(p, g, b, kCGEventMouseMoved, d);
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
    mouse(p, g, b, type, d);
    return @"ok";
}
NSString *operate(NSDictionary *d, id w) {
    NSString *t = d[@"op"];
    pid_t p = [d[@"pid"] intValue];
    unsigned i = [d[@"id"] unsignedIntValue];
    if (!i || !axOwned(w, p) || wid(w) != i || isLocked() || !AXIsProcessTrusted() || IsSecureEventInputEnabled())
        return @"missing";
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
            mouse(0, g, 0, kCGEventMouseMoved, event);
            return;
        }
        pid_t hit = desktopHit(g);
        if (!hit)
            return;
        if ([op isEqual:@"scroll"]) {
            CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, [event[@"dy"] intValue],
                                                         [event[@"dx"] intValue]);
            if (e) {
                CGEventSetLocation(e, g);
                CGEventSetFlags(e, [event[@"flags"] unsignedLongLongValue]);
                if (!isLocked())
                    CGEventPost(kCGHIDEventTap, e);
                CFRelease(e);
            }
            return;
        }
        if (!down)
            return;
        mouse(0, g, 0, kCGEventMouseMoved, event);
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
    mouse(0, g, b, type, event);
    if (up) {
        pointerWindow = 0;
        pointerOwner = 0;
    }
}
