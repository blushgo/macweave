#import <AppKit/AppKit.h>
#import "DockPipe.h"
#import "MacWeaveIcon.h"
#include <sys/stat.h>

static NSImage *applicationImage(NSData *data) {
    if (data.length != MWDockBytes)
        return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef image = CGImageCreate(MWDockSide, MWDockSide, 8, 32, MWDockSide * 4, rgb,
                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, true,
                                     kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(rgb);
    if (!image)
        return nil;
    NSImage *icon = [[NSImage alloc] initWithCGImage:image size:NSMakeSize(256, 256)];
    CGImageRelease(image);
    return icon;
}

static void drawDockBadge(void) {
    // 32% of the 256-point canvas, including the white keyline.
    NSRect badge = NSMakeRect(172, 2, 82, 82);
    [NSGraphicsContext saveGraphicsState];
    [NSColor.whiteColor setFill];
    [MWIconRect(badge, 20) fill];
    NSRect tile = NSInsetRect(badge, 4, 4);
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextTranslateCTM(context, NSMinX(tile), NSMinY(tile));
    CGContextScaleCTM(context, NSWidth(tile) / 848, NSHeight(tile) / 848);
    CGContextTranslateCTM(context, -88, -88);
    MWDrawMacWeaveIcon(YES);
    [NSGraphicsContext restoreGraphicsState];
}

static NSImage *remoteIcon(NSString *name, NSImage *icon) {
    return [NSImage imageWithSize:NSMakeSize(256, 256) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        if (icon) {
            [icon drawInRect:rect];
        } else {
            [[NSColor colorWithHue:(name.hash % 360) / 360.0 saturation:.68 brightness:.74 alpha:1] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 20, 20) xRadius:48 yRadius:48] fill];
            NSString *letter = [name substringWithRange:[name rangeOfComposedCharacterSequenceAtIndex:0]];
            NSDictionary *attrs = @{NSFontAttributeName : [NSFont boldSystemFontOfSize:104],
                                     NSForegroundColorAttributeName : NSColor.whiteColor};
            NSSize size = [letter sizeWithAttributes:attrs];
            [letter drawAtPoint:NSMakePoint(128 - size.width / 2, 128 - size.height / 2) withAttributes:attrs];
        }
        drawDockBadge();
        return YES;
    }];
}

@interface MWDockDelegate : NSObject <NSApplicationDelegate>
@property(strong) NSRunningApplication *parent;
@property(copy) NSString *name;
@property(strong) NSImage *icon;
@property double ready;
@end
@implementation MWDockDelegate
- (void)refreshIcon {
    NSApp.applicationIconImage = remoteIcon(self.name, self.icon);
    [NSApp.dockTile display];
}
- (void)showRemoteWindow:(id)sender {
    double now = NSProcessInfo.processInfo.systemUptime;
    if (now < self.ready || self.parent.terminated)
        return;
    self.ready = now + .2;
    [NSApp yieldActivationToApplication:self.parent];
    if (write(STDOUT_FILENO, "A", 1) != 1)
        [NSApp terminate:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.ready = NSProcessInfo.processInfo.systemUptime + .3;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [self refreshIcon];
    // Dock can replace an early icon with the bundle default while registering a new regular app.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self refreshIcon];
    });
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self showRemoteWindow:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    [self showRemoteWindow:nil];
    return NO;
}
- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    NSMenu *menu = [NSMenu new];
    NSString *title = [@"显示远程窗口 · " stringByAppendingString:self.name];
    [menu addItemWithTitle:title action:@selector(showRemoteWindow:) keyEquivalent:@""].target = self;
    return menu;
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
}
@end

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        struct stat input, output;
        if (getppid() <= 1 || fstat(STDIN_FILENO, &input) || !S_ISFIFO(input.st_mode) ||
            fstat(STDOUT_FILENO, &output) || !S_ISFIFO(output.st_mode))
            return 1;
        NSRunningApplication *parent = [NSRunningApplication runningApplicationWithProcessIdentifier:getppid()];
        if (![parent.bundleIdentifier isEqual:@"io.github.blushgo.macweave.client"])
            return 1;
        NSDictionary *info = MWReadDockIdentity(STDIN_FILENO);
        if (![info[@"app"] length] || parent.terminated)
            return 1;
        [NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) MWDockDelegate *delegate = [MWDockDelegate new];
        delegate.parent = parent;
        delegate.name = info[@"app"];
        delegate.ready = DBL_MAX;
        NSApp.delegate = delegate;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSData *data = MWReadDockPixels(STDIN_FILENO);
            if (data)
                dispatch_async(dispatch_get_main_queue(), ^{
                    delegate.icon = applicationImage(data);
                    [delegate refreshIcon];
                });
            char byte;
            while (read(STDIN_FILENO, &byte, 1) == -1 && errno == EINTR) {}
            // Also clean up if the parent disappeared without running its termination handler.
            MWRemoveDockCopy(NSBundle.mainBundle.bundleURL);
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSApp terminate:nil];
            });
            // A menu tracking loop must not leave a disconnected app in the Dock.
            sleep(2);
            _exit(0);
        });
        [NSApp run];
        return 0;
    }
}
