#import "Candidates.h"
#import "Catalog.h"
#import "Access.h"
#import "Outbox.h"
#import "Capture.h"
#import "Composition.h"
#import "Language.h"
#import <ImageIO/ImageIO.h>

// One short-lived, main-queue session per focused editor. A new key may arrive
// while ScreenCaptureKit is collecting a frame from the previous composition.
@interface MWComposition : NSObject
@property pid_t pid;
@property unsigned parent, panel, revision;
@property CGRect frame;
@property double lastKey;
@property BOOL pending;
@property(copy) NSData *lastImage;
@end
@implementation MWComposition
@end
static MWComposition *current;
static unsigned revision;

static BOOL focused(MWComposition *c) {
    return c && current == c && targetFocused(c.pid, c.parent) && [language() isEqual:@"P"];
}
static void hide(MWComposition *c) {
    if (c.panel)
        notifyClient(@{@"event" : @"candidates", @"id" : @(c.parent), @"pid" : @(c.pid), @"panel" : @0});
    c.panel = 0;
    c.lastImage = nil;
}
void stopCandidates(void) {
    if (current)
        hide(current);
    current = nil;
}

// Only a small popup belonging to the focused process is eligible. Never
// substitute a display crop, which could include another application's pixels.
static SCWindow *findPanel(SCShareableContent *content, MWComposition *c, CGRect parent) {
    for (SCWindow *w in content.windows)
        if (w.isOnScreen && w.windowID != c.parent &&
            MWMatchesPanel(w.owningApplication.processID, c.pid, w.windowLayer, parent, w.frame))
            return w;
    return nil;
}
static NSData *encodePanel(CGImageRef image) {
    if (!image || CGImageGetWidth(image) > 3200 || CGImageGetHeight(image) > 192)
        return nil;
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest =
        CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, CFSTR("public.png"), 1, NULL);
    if (!dest)
        return nil;
    CGImageDestinationAddImage(dest, image, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok && data.length <= 1024 * 1024 ? data : nil;
}

static void schedule(MWComposition *c, double delay);
static void finishSample(MWComposition *c, SCWindow *panel, CGRect parent, NSData *image) {
    if (current != c)
        return;
    c.pending = NO;
    if (!focused(c)) {
        stopCandidates();
        return;
    }
    if (!image || !panel) {
        hide(c);
        if (now() - c.lastKey > .45) {
            stopCandidates();
            return;
        }
    } else {
        CGRect frame = CGRectOffset(panel.frame, -parent.origin.x, -parent.origin.y);
        if (panel.windowID != c.panel || !CGRectEqualToRect(frame, c.frame) || ![c.lastImage isEqual:image]) {
            c.revision = ++revision;
            c.panel = panel.windowID;
            c.frame = frame;
            c.lastImage = image;
            notifyClient(@{
                @"event" : @"candidates", @"id" : @(c.parent), @"pid" : @(c.pid), @"panel" : @(c.panel),
                @"revision" : @(c.revision), @"rect" : shape(frame), @"png" : [image base64EncodedStringWithOptions:0]
            });
        }
    }
    schedule(c, now() - c.lastKey < .38 ? .045 : .16);
}
static void capture(MWComposition *c) {
    if (current != c)
        return;
    if (!focused(c)) {
        stopCandidates();
        return;
    }
    CGRect parent = box(exactWindow(c.pid, c.parent));
    switch (MWPanelSample(parent, congested())) {
        case MWRetryPanel:
            c.pending = NO;
            schedule(c, .16);
            return;
        case MWNoPanel:
            finishSample(c, nil, parent, nil);
            return;
        case MWReadPanel:
            break;
    }
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
        onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            SCWindow *w = error ? nil : findPanel(content, c, parent);
            if (!w || isLocked()) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    finishSample(c, nil, parent, nil);
                });
                return;
            }
            SCStreamConfiguration *cfg = [SCStreamConfiguration new];
            cfg.width = round(2 * w.frame.size.width);
            cfg.height = round(2 * w.frame.size.height);
            cfg.showsCursor = NO;
            cfg.ignoreShadowsSingleWindow = YES;
            cfg.includeChildWindows = NO;
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:w];
            [SCScreenshotManager captureImageWithFilter:filter
                configuration:cfg
                completionHandler:^(CGImageRef image, NSError *err) {
                    NSData *data = err ? nil : encodePanel(image);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        finishSample(c, w, parent, data);
                    });
                }];
        }];
}
static void schedule(MWComposition *c, double delay) {
    if (c.pending)
        return;
    c.pending = YES;
    later(delay, ^{
        capture(c);
    });
}
void candidatesAfterKey(pid_t pid, unsigned parent) {
    if (!syncingWindows() || ![language() isEqual:@"P"]) {
        stopCandidates();
        return;
    }
    if (!current || current.pid != pid || current.parent != parent) {
        stopCandidates();
        current = [MWComposition new];
        current.pid = pid;
        current.parent = parent;
    }
    current.lastKey = now();
    schedule(current, .035);
}

// A click may only land on the very same, still-unobscured candidate strip.
// Ordinary document clicks continue to use the stricter AX hit test in Input.m.
static BOOL topPanel(MWComposition *c, CGRect frame, CGPoint point) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *row in rows) {
        CGRect r;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(id)kCGWindowBounds], &r) ||
            !CGRectContainsPoint(r, point) || [row[(id)kCGWindowAlpha] doubleValue] == 0)
            continue;
        return [row[(id)kCGWindowOwnerPID] intValue] == c.pid &&
               [row[(id)kCGWindowNumber] unsignedIntValue] == c.panel &&
               [row[(id)kCGWindowLayer] intValue] == 20 && CGRectEqualToRect(r, frame);
    }
    return NO;
}
NSString *chooseCandidate(NSDictionary *d, pid_t pid, unsigned parent) {
    MWComposition *c = current;
    if (!c.panel || c.pid != pid || c.parent != parent || ![d[@"panel"] isEqual:@(c.panel)] ||
        ![d[@"revision"] isEqual:@(c.revision)] || !focused(c))
        return @"stale";
    if (![d[@"x"] isKindOfClass:NSNumber.class] || ![d[@"y"] isKindOfClass:NSNumber.class])
        return @"invalid";
    double x = [d[@"x"] doubleValue], y = [d[@"y"] doubleValue];
    if (!(x >= 0 && y >= 0 && x < 1 && y < 1))
        return @"invalid";
    CGRect r = box(exactWindow(pid, parent));
    if (!goodRect(r))
        return @"missing";
    CGRect frame = CGRectOffset(c.frame, r.origin.x, r.origin.y);
    CGPoint p = CGPointMake(frame.origin.x + x * frame.size.width, frame.origin.y + y * frame.size.height);
    if (!topPanel(c, frame, p) || !focused(c))
        return @"occluded";
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, p, kCGMouseButtonLeft);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, p, kCGMouseButtonLeft);
    if (down && up) {
        CGEventSetIntegerValueField(down, kCGMouseEventClickState, 1);
        CGEventSetIntegerValueField(up, kCGMouseEventClickState, 1);
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down)
        CFRelease(down);
    if (up)
        CFRelease(up);
    return down && up ? @"ok" : @"failed";
}
