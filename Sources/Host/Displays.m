#import "Access.h"
#import "Displays.h"
#import "VirtualDisplay.h"
// Runtime-only macOS interfaces. Existing screens are never reconfigured.
// Use standard AXFullScreen if these interfaces or the required modes are absent.
@interface Seat : NSObject
@property(strong) id<MWExtra> display;
@property pid_t pid;
@property unsigned window;
@property CGPoint origin;
@property double after;
@property int slot;
@property BOOL moved;
@end
@implementation Seat
@end
static NSMutableDictionary<NSNumber *, Seat *> *seats;
static BOOL busy;
static BOOL configure(Seat *s) {
    CGDirectDisplayID num = s.display.displayID;
    if (!num || num == CGMainDisplayID() || !CGDisplayIsActive(num) || CGDisplayIsInMirrorSet(num))
        return NO;
    NSArray *all = CFBridgingRelease(CGDisplayCopyAllDisplayModes(
        num, (__bridge CFDictionaryRef)
                 @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES}));
    for (id o in all) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)o;
        if (!MWIs5KMode(m))
            continue;
        CGDisplayConfigRef c = NULL;
        if (CGBeginDisplayConfiguration(&c))
            return NO;
        if (CGConfigureDisplayWithDisplayMode(c, num, m, NULL) ||
            CGConfigureDisplayOrigin(c, num, s.slot * 2560, 0)) {
            CGCancelDisplayConfiguration(c);
            return NO;
        }
        return !CGCompleteDisplayConfiguration(c, kCGConfigureForSession);
    }
    return NO;
}
static void moveTo(id w, CGPoint point) {
    setAX(w, @"AXPosition", CFBridgingRelease(AXValueCreate(kAXValueCGPointType, &point)));
}
static void releaseSeat(Seat *s, id w) {
    if (w && s.moved && CGRectIntersectsRect(box(w), CGDisplayBounds(s.display.displayID)) &&
        ![av(w, @"AXFullScreen") boolValue] && !isLocked())
        moveTo(w, s.origin);
    s.display = nil;
    [seats removeObjectForKey:@(s.window)];
}
NSString *toggleRemote(pid_t p, unsigned i, id w, BOOL full) {
    if ([av(w, @"AXFullScreen") boolValue] == full)
        return @"ok";
    if (busy)
        return @"busy";
    if (!seats)
        seats = [NSMutableDictionary dictionary];
    if (!full && seats[@(i)])
        seats[@(i)].after = now() + 1.25;
    CGDirectDisplayID main = CGMainDisplayID();
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(main);
    BOOL hi = MWIs5KMode(m);
    if (m)
        CGDisplayModeRelease(m);
    if (!full || !hi || seats.count >= 2 || seats[@(i)] || !NSScreen.screensHaveSeparateSpaces ||
        NSScreen.screens.count != seats.count + 1 || CGDisplayIsInMirrorSet(main) ||
        !CGRectIntersectsRect(box(w), CGDisplayBounds(main)))
        return setAX(w, @"AXFullScreen", @(full)) ? @"unsupported" : @"ok";
    Seat *s = [Seat new];
    s.pid = p;
    s.window = i;
    s.origin = box(w).origin;
    s.slot = 1;
    for (Seat *item in seats.allValues)
        if (item.slot == 1)
            s.slot = 2;
    s.display = MWMakeDisplay(s.slot);
    if (!s.display)
        return setAX(w, @"AXFullScreen", @YES) ? @"unsupported" : @"ok";
    busy = YES;
    s.after = now() + 5;
    seats[@(i)] = s;
    later(1.1, ^{
        if (!s.display)
            return;
        BOOL ready = CGMainDisplayID() == main && configure(s);
        later(.45, ^{
            busy = NO;
            if (!s.display)
                return;
            id target = exactWindow(p, i);
            if (!target || !targetFocused(p, i) || [av(target, @"AXFullScreen") boolValue]) {
                releaseSeat(s, nil);
                return;
            }
            CGRect screen = CGDisplayBounds(s.display.displayID);
            if (!ready || !CGRectEqualToRect(screen, CGRectMake(2560 * s.slot, 0, 2560, 1440)) ||
                CGDisplayIsInMirrorSet(s.display.displayID)) {
                releaseSeat(s, nil);
                if (targetFocused(p, i))
                    setAX(target, @"AXFullScreen", @YES);
                return;
            }
            moveTo(target, CGPointMake(screen.origin.x + 16, 40));
            s.moved = YES;
            later(.25, ^{
                id dest = exactWindow(p, i);
                if (!s.display || !dest || !targetFocused(p, i) || setAX(dest, @"AXFullScreen", @YES))
                    releaseSeat(s, dest);
            });
        });
    });
    return @"ok";
}
void displayMaintenance(void) {
    for (Seat *s in seats.allValues) {
        if (now() < s.after)
            continue;
        id w = exactWindow(s.pid, s.window);
        if (!w || ![av(w, @"AXFullScreen") boolValue])
            releaseSeat(s, w);
    }
}
int extraDisplays(void) {
    return (int)seats.count;
}
void shutdownDisplays(void) {
    for (Seat *s in seats.allValues)
        s.display = nil;
    [seats removeAllObjects];
}
