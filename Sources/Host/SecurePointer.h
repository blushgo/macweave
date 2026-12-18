#pragma once
#import "Access.h"
#import "Pointer.h"

// Secure input is session-wide. Prove the actual, visible target of each
// event without reading a value, a title or the secure input owner's identity.
static BOOL MWPlainElement(NSString *role, NSString *subrole, BOOL protected) {
    return role.length && !protected && ![subrole isEqual:@"AXSecureTextField"] &&
           ![role isEqual:@"AXTextField"] && ![role isEqual:@"AXSecureTextField"] &&
           ![role isEqual:@"AXMenu"] &&
           ![role isEqual:@"AXMenuItem"] && ![role isEqual:@"AXMenuBar"] &&
           !MWTransientKind(role, subrole);
}

// Unsupported optional attributes are normal. An AX timeout or a dead
// element must never be interpreted as "unprotected".
static BOOL MWOptionalAX(id element, NSString *key, id *value) {
    CFTypeRef raw = NULL;
    AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)key, &raw);
    *value = CFBridgingRelease(raw);
    return err == kAXErrorSuccess || err == kAXErrorAttributeUnsupported || err == kAXErrorNoValue;
}

static BOOL MWOrdinaryWindow(id element, id window, pid_t pid) {
    id modal, sheets, children;
    if (!axOwned(window, pid) || !isRole(window, @"AXWindow") ||
        ![av(window, @"AXSubrole") isEqual:@"AXStandardWindow"] ||
        ![av(window, @"AXMinimized") isEqual:@NO] || !MWOptionalAX(window, @"AXModal", &modal) ||
        [modal boolValue] || !MWOptionalAX(window, @"AXSheets", &sheets) || [sheets count] ||
        !MWOptionalAX(window, @"AXChildren", &children))
        return NO;
    for (id child in children) {
        NSString *role = av(child, @"AXRole");
        if (!role || [role isEqual:@"AXSheet"] || [role isEqual:@"AXPopover"])
            return NO;
    }
    // A child of a protected field or attached sheet can itself be a
    // generic group. Fail closed on incomplete or cyclic parent chains.
    for (unsigned n = 0; element && n < 32; n++) {
        id subrole, protected;
        if (!axOwned(element, pid) || !MWOptionalAX(element, @"AXSubrole", &subrole) ||
            !MWOptionalAX(element, @"AXProtectedContent", &protected) ||
            !MWPlainElement(av(element, @"AXRole"), subrole, [protected boolValue]))
            return NO;
        if ([element isEqual:window])
            return YES;
        element = av(element, @"AXParent");
    }
    return NO;
}

typedef struct {
    pid_t pid;
    unsigned window;
} MWPointerTarget;

static BOOL MWSamePointerTarget(MWPointerTarget a, MWPointerTarget b) {
    return a.pid > 1 && a.window && a.pid == b.pid && a.window == b.window;
}

static MWPointerTarget MWVerifiedPointerTarget(CGPoint point, BOOL mirror) {
    const MWPointerTarget none = {0};
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!front.bundleIdentifier.length || MWProtectedApplication(front.bundleIdentifier))
        return none;
    AXUIElementRef sys = AXUIElementCreateSystemWide(), hit = NULL;
    if (!sys)
        return none;
    AXError result = AXUIElementCopyElementAtPosition(sys, point.x, point.y, &hit);
    CFRelease(sys);
    id element = CFBridgingRelease(hit);
    pid_t pid = 0;
    if (result || !element || AXUIElementGetPid((__bridge AXUIElementRef)element, &pid) || pid <= 1)
        return none;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!eligible(app) || !app.bundleIdentifier.length || app.hidden ||
        app.activationPolicy != NSApplicationActivationPolicyRegular)
        return none;
    id window = isRole(element, @"AXWindow") ? element : av(element, @"AXWindow");
    unsigned index = wid(window);
    if (!index || !MWOrdinaryWindow(element, window, pid) || !CGRectContainsPoint(box(window), point))
        return none;
    if (mirror && (pid != front.processIdentifier || wid(focusedWindow(appRef(pid), pid)) != index))
        return none;
    // WindowServer and AX must agree. Ignore transparent non-interactive
    // system overlays only when AppKit still resolves the very same window.
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, index));
    NSDictionary *row = rows.count == 1 ? rows.firstObject : nil;
    if (![row[(id)kCGWindowIsOnscreen] boolValue] || ![row[(id)kCGWindowLayer] isEqual:@0] ||
        ![row[(id)kCGWindowOwnerPID] isEqual:@(pid)] || [row[(id)kCGWindowAlpha] doubleValue] <= 0)
        return none;
    NSPoint local = NSMakePoint(point.x, CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID())) - point.y);
    if ([NSWindow windowNumberAtPoint:local belowWindowWithWindowNumber:0] != index ||
        active() != front.processIdentifier || isLocked())
        return none;
    return (MWPointerTarget){pid, index};
}
