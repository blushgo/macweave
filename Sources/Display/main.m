#import "StartPolicy.h"
#import "VirtualDisplay.h"

// This process owns one virtual display for the lifetime of a GUI login.
// No connection, capture, accessibility or input machinery runs here.
static id<MWExtra> desktop;
static unsigned generation;

static BOOL ready(CGDirectDisplayID display) {
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    BOOL result = MWIs5KMode(mode);
    if (mode)
        CGDisplayModeRelease(mode);
    return result;
}
static BOOL mayStart(void) {
    CGDirectDisplayID ids[2] = {0};
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(2, ids, &count) != kCGErrorSuccess)
        return NO;
    CGDirectDisplayID d = ids[0];
    return MWMayCreateDesktop(count, d ? CGDisplayVendorNumber(d) : 0, d ? CGDisplayModelNumber(d) : 0,
                              d && CGDisplayIsBuiltin(d), d && CGDisplayIsInMirrorSet(d), d && ready(d));
}
static BOOL ours(CGDirectDisplayID d) {
    return d && CGDisplayIsActive(d) && !CGDisplayIsInMirrorSet(d) && CGDisplayVendorNumber(d) == MWDisplayVendor &&
           CGDisplayModelNumber(d) == MWDisplayProduct && CGDisplaySerialNumber(d) == MWDisplaySerial;
}
static BOOL selectMode(CGDirectDisplayID d) {
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(
        d, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes : @YES}));
    for (id value in modes) {
        CGDisplayModeRef m = (__bridge CGDisplayModeRef)value;
        if (!MWIs5KMode(m))
            continue;
        CGDisplayConfigRef c = NULL;
        if (CGBeginDisplayConfiguration(&c))
            return NO;
        if (!ours(d) || CGConfigureDisplayWithDisplayMode(c, d, m, NULL)) {
            CGCancelDisplayConfiguration(c);
            return NO;
        }
        return !CGCompleteDisplayConfiguration(c, kCGConfigureForSession);
    }
    return NO;
}

// WindowServer can publish the display before its HiDPI modes are available.
// Re-check after a handoff without promoting, moving or resizing another display.
static void settle(unsigned ticket, int retries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (ticket != generation)
            return;
        CGDirectDisplayID d = desktop.displayID;
        if (ours(d)) {
            if (ready(d))
                return;
            if (selectMode(d) && ready(d))
                return;
        }
        if (retries > 0)
            settle(ticket, retries - 1);
        else
            NSLog(@"MacWeave Display could not confirm 2560 x 1440 HiDPI at 60 Hz.");
    });
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (!mayStart())
            return 0;
        desktop = MWMakeDisplay(0);
        if (!desktop) {
            NSLog(@"Cannot create the virtual desktop on this system.");
            return 1;
        }
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
                                                        object:NSApp
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *notification) {
                                                        settle(++generation, 7);
                                                    }];
        settle(++generation, 11);
        [NSApp run];
    }
    return 0;
}
