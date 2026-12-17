#import "Access.h"
// Runtime-only macOS interfaces. Existing screens are never reconfigured.
// Use standard AXFullScreen if these interfaces or the required modes are absent.
@protocol Descriptor
@property(strong) dispatch_queue_t queue;
@property(copy) NSString *name;
@property unsigned maxPixelsHigh, maxPixelsWide, serialNum, productID, vendorID;
@property CGSize sizeInMillimeters;
@property(copy) void (^terminationHandler)(id, id);
@end
@protocol Modes
@property(copy) NSArray *modes;
@property unsigned hiDPI;
@end
@protocol Mode
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(CGFloat)rate;
@end
@protocol Extra
@property(readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)settings;
@end
@interface Seat : NSObject
@property(strong) id<Extra> display;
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
static BOOL match(CGDisplayModeRef m) {
    return m && CGDisplayModeGetWidth(m) == 2560 && CGDisplayModeGetHeight(m) == 1440 &&
           CGDisplayModeGetPixelWidth(m) == 5120 && CGDisplayModeGetPixelHeight(m) == 2880 &&
           fabs(CGDisplayModeGetRefreshRate(m) - 60) < .5;
}
static BOOL configure(Seat *s) {
    CGDirectDisplayID num = s.display.displayID;
    if (!num || num == CGMainDisplayID() || !CGDisplayIsActive(num) || CGDisplayIsInMirrorSet(num))
        return NO;
    NSArray *all = CFBridgingRelease(CGDisplayCopyAllDisplayModes(
        num, (__bridge CFDictionaryRef)
                 @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES}));
    for (id o in all) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)o;
        if (!match(m))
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
static id<Extra> makeDisplay(int slot) {
    Class desc = NSClassFromString(@"CGVirtualDisplayDescriptor"),
          mode = NSClassFromString(@"CGVirtualDisplayMode"),
          settings = NSClassFromString(@"CGVirtualDisplaySettings"),
          display = NSClassFromString(@"CGVirtualDisplay");
    if (!desc || !mode || !settings || !display)
        return nil;
    @try {
        id<Descriptor> d = [desc new];
        d.queue = dispatch_queue_create("macweave.screen", DISPATCH_QUEUE_SERIAL);
        d.name = [NSString stringWithFormat:@"MacWeave %d", slot];
        d.maxPixelsWide = 5120;
        d.maxPixelsHigh = 2880;
        d.vendorID = 0x7212;
        d.productID = 0x42;
        d.serialNum = 0x605100 + slot;
        d.sizeInMillimeters = CGSizeMake(600, 337.5);
        d.terminationHandler = ^(id a, id b) {
        };
        id<Extra> v = [(id<Extra>)[display alloc] initWithDescriptor:d];
        if (!v)
            return nil;
        id<Modes> cfg = [settings new];
        cfg.hiDPI = 1;
        cfg.modes = @[
            [(id<Mode>)[mode alloc] initWithWidth:5120 height:2880 refreshRate:60],
            [(id<Mode>)[mode alloc] initWithWidth:2560 height:1440 refreshRate:60]
        ];
        return [v applySettings:cfg] ? v : nil;
    } @catch (NSException *exception) {
        return nil;
    }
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
    BOOL hi = match(m);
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
    s.display = makeDisplay(s.slot);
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
