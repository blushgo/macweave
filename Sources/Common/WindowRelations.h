#pragma once
#import "Platform.h"

// Apply the same exclusions to application windows and the desktop filter.
// Some authentication services use a different bundle suffix on each macOS release.
static inline BOOL MWProtectedApplication(NSString *identifier) {
    NSString *key = identifier.lowercaseString;
    if (!key.length)
        return NO;
    for (NSString *prefix in @[
             @"io.github.blushgo.macweave.", @"com.apple.loginwindow", @"com.apple.securityagent",
             @"com.apple.authorizationhost", @"com.apple.localauthentication", @"com.apple.coreauth",
             @"com.apple.authkitui", @"com.apple.usernotificationcenter", @"com.apple.tccd"
         ])
        if ([key hasPrefix:prefix])
            return YES;
    return NO;
}

// An ordinary dialog need not have a parent. Never infer one from z-order,
// the app's main window, a title or a coincident rectangle.
static inline NSString *MWTransientKind(NSString *role, NSString *subrole) {
    if ([role isEqual:@"AXSheet"] || [subrole isEqual:@"AXSheet"])
        return @"sheet";
    if ([role isEqual:@"AXPopover"] || [subrole isEqual:@"AXPopover"])
        return @"popover";
    if ([role isEqual:@"AXWindow"] &&
        ([subrole isEqual:@"AXDialog"] || [subrole isEqual:@"AXSystemDialog"]))
        return @"dialog";
    return nil;
}

static inline BOOL MWTransient(NSDictionary *row) {
    return [row[@"kind"] length] || [row[@"parent"] unsignedIntValue];
}

static inline BOOL MWCanControlTransient(NSString *kind, pid_t owner, unsigned window, pid_t active, unsigned focus) {
    return owner > 1 && window && (!kind.length || (owner == active && window == focus));
}

// Key-up and autorepeat belong to the original key-down, even when a new
// key window belongs to the same process. Store no typed characters.
static inline NSNumber *MWKeyOwner(pid_t pid, unsigned window) {
    return pid > 1 && window ? @(((uint64_t)pid << 32) | window) : nil;
}
static inline BOOL MWKeyTransition(NSNumber *held, NSNumber *owner, BOOL down, BOOL repeat) {
    if (!owner || (repeat && !down))
        return NO;
    return down && !repeat ? held == nil : [held isEqual:owner];
}

// Catalog rectangles are in display-relative top-left points. AppKit child
// frames are absolute bottom-left points, including on a scaled full screen.
static inline CGRect MWChildFrame(CGRect local, NSDictionary *parent, NSDictionary *child) {
    if (![child[@"parent"] unsignedIntValue] || ![parent[@"id"] isEqual:child[@"parent"]] ||
        ![child[@"id"] unsignedIntValue] || [child[@"id"] isEqual:parent[@"id"]] ||
        [parent[@"pid"] intValue] <= 1 || ![child[@"pid"] isEqual:parent[@"pid"]] ||
        ![child[@"display"] isEqual:parent[@"display"]] || !goodRect(local))
        return CGRectZero;
    CGRect p = unpack(parent[@"rect"]), c = unpack(child[@"rect"]);
    if (!goodRect(p) || !goodRect(c))
        return CGRectZero;
    CGFloat sx = local.size.width / p.size.width, sy = local.size.height / p.size.height;
    CGRect frame = CGRectMake(CGRectGetMinX(local) + (CGRectGetMinX(c) - CGRectGetMinX(p)) * sx,
                              CGRectGetMaxY(local) - (CGRectGetMaxY(c) - CGRectGetMinY(p)) * sy,
                              c.size.width * sx, c.size.height * sy);
    return goodRect(frame) ? frame : CGRectZero;
}
