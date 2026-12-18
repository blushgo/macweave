#pragma once
#import "Wire.h"
#import "Platform.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
// macOS provides no public conversion from an AX window to its WindowServer identifier.
// Fall back to screen-only previews if the symbol is unavailable.
extern AXError _AXUIElementGetWindow(AXUIElementRef, CGWindowID *) __attribute__((weak_import));
static id av(id e, NSString *k) {
    if (!e)
        return nil;
    CFTypeRef v = NULL;
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)k, &v);
    return CFBridgingRelease(v);
}
static unsigned wid(id w) {
    CGWindowID i = 0;
    if (w && _AXUIElementGetWindow)
        _AXUIElementGetWindow((__bridge AXUIElementRef)w, &i);
    return i;
}
static id appRef(pid_t pid) {
    AXUIElementRef a = AXUIElementCreateApplication(pid);
    if (!a)
        return nil;
    AXUIElementSetMessagingTimeout(a, .15);
    return CFBridgingRelease(a);
}
static CGRect box(id w) {
    id o = av(w, @"AXPosition"), s = av(w, @"AXSize");
    CGRect r = CGRectZero;
    if (o && s) {
        AXValueGetValue((__bridge AXValueRef)o, kAXValueCGPointType, &r.origin);
        AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &r.size);
    }
    return r;
}
static id sheet(id win) {
    if ([av(win, @"AXRole") isEqual:@"AXSheet"])
        return win;
    for (id e in av(win, @"AXSheets"))
        return e;
    for (id e in av(win, @"AXChildren"))
        if ([av(e, @"AXRole") isEqual:@"AXSheet"])
            return e;
    return nil;
}

static pid_t active(void) {
    return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
}
static AXError act(id e, NSString *action) {
    if (!e)
        return kAXErrorInvalidUIElement;
    return AXUIElementPerformAction((__bridge AXUIElementRef)e, (__bridge CFStringRef)action);
}
static NSArray *children(id e) {
    return av(e, @"AXChildren") ?: @[];
}
static BOOL isRole(id e, NSString *r) {
    return [av(e, @"AXRole") isEqual:r];
}
static id submenu(id i) {
    for (id x in children(i))
        if (isRole(x, @"AXMenu"))
            return x;
    return nil;
}
static int setAX(id w, NSString *key, id value) {
    return AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, (__bridge CFStringRef)key,
                                        (__bridge CFTypeRef)value);
}

static BOOL eligible(NSRunningApplication *a) {
    if (!a || a.terminated || a.processIdentifier == getpid())
        return NO;
    NSString *b = a.bundleIdentifier ?: @"";
    if ([b hasPrefix:@"io.github.blushgo.macweave."] || [@[
            @"com.apple.loginwindow", @"com.apple.SecurityAgent", @"com.apple.UserNotificationCenter",
            @"com.apple.controlcenter", @"com.apple.systemuiserver", @"com.apple.dock", @"com.apple.WindowManager",
            @"com.apple.notificationcenterui", @"com.apple.authorizationhost"
        ] containsObject:b])
        return NO;
    return a.activationPolicy == NSApplicationActivationPolicyRegular ||
           a.activationPolicy == NSApplicationActivationPolicyAccessory;
}
static id exactWindow(pid_t p, unsigned i) {
    if (!i || p <= 1 || !eligible([NSRunningApplication runningApplicationWithProcessIdentifier:p]))
        return nil;
    for (id w in av(appRef(p), @"AXWindows")) {
        if (wid(w) == i)
            return w;
        id child = sheet(w);
        if (child && wid(child) == i)
            return child;
    }
    return nil;
}
static BOOL targetFocused(pid_t p, unsigned i) {
    if (isLocked() || active() != p || !i)
        return NO;
    id x = av(appRef(p), @"AXFocusedWindow");
    id s = sheet(x);
    return s ? (wid(s) == i) : wid(x) == i;
}
NSArray *menuTreeFor(pid_t pid);
NSString *performMenu(NSDictionary *d, pid_t pid, CGWindowID wid);
NSDictionary *lights(id w);
NSString *operate(NSDictionary *d, id w);
void releaseInput(void);
void releaseHeldKeys(void);
void desktopPointer(NSDictionary *event, CGRect bounds);
void shutdownDisplays(void);
int extraDisplays(void);
NSString *toggleRemote(pid_t pid, CGWindowID num, id window, BOOL full);
void displayMaintenance(void);
