#import "Desktop.h"
#import "Access.h"
#import "Capture.h"
#import "Bridge.h"
#import "Catalog.h"
#import "Session.h"

static int output = -1;
static dispatch_queue_t writer;
static atomic_int queued;
static atomic_bool ended;
static double heartbeat;
static _Atomic(MWSessionPhase) phase;
static BOOL canWait;
BOOL congested(void) {
    return phase != MWStreaming || queued > 5 * 1024 * 1024 || ended;
}
static BOOL enqueue(NSData *data, BOOL status) {
    if (ended || (!status && (phase != MWStreaming || queued > 10 * 1024 * 1024)) || !data.length || output < 0)
        return NO;
    atomic_fetch_add(&queued, (int)data.length);
    dispatch_async(writer, ^{
        // Discard queued frames and catalog events when the screen locks.
        if (!ended && (status || phase == MWStreaming) && !ioWrite(output, data.bytes, data.length))
            ended = YES;
        atomic_fetch_sub(&queued, (int)data.length);
    });
    return YES;
}
BOOL sendPacket(NSData *data) {
    return enqueue(data, NO);
}
void notifyClient(NSDictionary *d) {
    sendPacket(message(d));
}
static void stopSharing(void) {
    endCatalog();
    releaseInput();
    shutdownDisplays();
}
static void finish(void) {
    ended = YES;
    stopSharing();
    [NSApp terminate:nil];
}
static void checkSession(void) {
    MWSessionPhase previous = phase;
    if (previous != MWStreaming && previous != MWWaitingForUnlock)
        return;
    MWSessionPhase next = checkScreen(previous, isLocked(), canWait);
    if (next == previous)
        return;
    phase = next;
    if (next == MWRefused) {
        finish();
    } else if (next == MWWaitingForUnlock) {
        stopSharing();
        enqueue(message(@{@"event" : @"locked"}), YES);
    } else {
        enqueue(message(@{@"event" : @"unlocked"}), YES);
        // The viewer closes this channel on receipt. Bound the wait if it stalls.
        later(3, ^{
            finish();
        });
    }
}
static void handle(NSDictionary *d) {
    NSString *op = d[@"op"];
    if (ended)
        return;
    if (phase == MWAwaitHello) {
        if (![op isEqual:@"hello"] || [d[@"v"] intValue] != MWProtocolVersion) {
            ended = YES;
            return;
        }
        BOOL sc = CGPreflightScreenCaptureAccess(), ax = AXIsProcessTrusted(), locked = isLocked();
        int lock = claimSession();
        canWait = [d[@"waitForUnlock"] isEqual:@YES];
        phase = beginSession(sc && ax, lock < 0, locked, canWait);
        enqueue(message(@{
            @"event" : @"hello",
            @"v" : @(MWProtocolVersion),
            @"sc" : @(sc),
            @"ax" : @(ax),
            @"locked" : @(locked),
            @"busy" : @(lock < 0),
            @"holding" : @(phase == MWWaitingForUnlock)
        }), YES);
        if (phase == MWRefused) {
            later(.3, ^{
                finish();
            });
            return;
        }
        heartbeat = now();
        if (phase == MWStreaming)
            startCatalog();
        return;
    }
    if ([op isEqual:@"bye"]) {
        finish();
        return;
    }
    checkSession();
    if (phase != MWStreaming && phase != MWWaitingForUnlock)
        return;
    if ([op isEqual:@"ping"]) {
        heartbeat = now();
        if (queued < 1024 * 1024)
            enqueue(message(@{@"event" : @"pong"}), YES);
        return;
    }
    if (phase == MWStreaming)
        request(d);
}
static void run(NSString *token) {
    int input = sessionChannel(token, NO);
    output = sessionChannel(token, YES);
    if (input < 0 || output < 0)
        exit(70);
    writer = dispatch_queue_create("macweave.out", DISPATCH_QUEUE_SERIAL);
    heartbeat = now();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        while (!ended) {
            @autoreleasepool {
                MWHeader h = {0};
                if (!ioRead(input, &h, sizeof(h)) || !validHeader(h) || h.kind != MWControl ||
                    h.count > MWMaxCommandBytes)
                    break;
                NSMutableData *data = [NSMutableData dataWithLength:h.count];
                if (!ioRead(input, data.mutableBytes, h.count))
                    break;
                NSDictionary *msg = decodeMessage(data);
                if (![msg[@"op"] isKindOfClass:NSString.class])
                    break;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    handle(msg);
                });
            }
        }
        ended = YES;
    });
    repeat(.18, ^{
        if (ended || now() - heartbeat > 8)
            finish();
        else
            checkSession();
    });
    repeat(4, ^{
        if ((phase == MWStreaming || phase == MWWaitingForUnlock) &&
            (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess()))
            finish();
    });
}
@interface Setup : NSObject
@end
@implementation Setup
- (void)privacy:(NSButton *)sender {
    NSString *p = sender.tag ? @"Privacy_Accessibility" : @"Privacy_ScreenCapture";
    [NSWorkspace.sharedWorkspace
        openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?"
                                         stringByAppendingString:p]]];
}
- (void)show {
    NSAlert *a = [NSAlert new];
    a.messageText = @"MacWeave Host";
    a.informativeText =
        @"在系统设置中允许屏幕录制和辅助功能。共享主屏后，已配对的客户端还可以看到桌面、Dock 和通知，并操作主屏。";
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSButton *desktop = [NSButton checkboxWithTitle:@"同时共享主屏桌面和 Dock" target:nil action:nil];
    desktop.state = [prefs boolForKey:MWShareDesktop] ? NSControlStateValueOn : NSControlStateValueOff;
    [desktop sizeToFit];
    a.accessoryView = desktop;
    BOOL ax = AXIsProcessTrusted(), sc = CGPreflightScreenCaptureAccess();
    [a addButtonWithTitle:@"完成"];
    [a addButtonWithTitle:sc ? @"录屏已允许" : @"设置录屏…"];
    [a addButtonWithTitle:ax ? @"辅助功能已允许" : @"设置辅助功能…"];
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse reply = a.runModal;
    if (reply == NSAlertFirstButtonReturn)
        [prefs setBool:desktop.state == NSControlStateValueOn forKey:MWShareDesktop];
    if (reply > NSAlertFirstButtonReturn) {
        NSButton *b = [NSButton new];
        b.tag = reply == NSAlertThirdButtonReturn;
        [self privacy:b];
    }
}
@end
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if (argc == 2 && !strcmp(argv[1], "--bridge"))
            return relay();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        if (argc != 3 || strcmp(argv[1], "--session")) {
            [[Setup new] show];
            return 0;
        }
        id activity =
            [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                         reason:@"通过 SSH 同步窗口"];
        run([NSString stringWithUTF8String:argv[2]]);
        [NSApp run];
        [NSProcessInfo.processInfo endActivity:activity];
        return 0;
    }
}
