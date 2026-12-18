#import "Desktop.h"
#import "Access.h"
#import "Capture.h"
#import "Bridge.h"
#import "Catalog.h"
#import "Session.h"
#import "TransferServer.h"
#import "TransferPasteboard.h"
#import "Login.h"
#import "LoginScreen.h"

NSSet<NSString *> *MWExclusions;
BOOL MWDesktopAllowed, MWAudioAllowed;
static MWTransferServer *transfers;
static NSUInteger sessionTransfers;
static NSUInteger transferPreferences(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    return ([prefs boolForKey:MWAllowText] ? MWTransferText : 0) |
           ([prefs boolForKey:MWAllowFiles] ? MWTransferFiles : 0);
}
static void loadPolicy(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    id saved = [prefs objectForKey:MWExcludedBundleIDs] ?: @"";
    NSArray *keys = MWParseExclusions(saved);
    MWExclusions = keys ? [NSSet setWithArray:keys] : nil;
    MWDesktopAllowed = keys && !keys.count && [prefs boolForKey:MWShareDesktop];
    MWAudioAllowed = keys && [prefs boolForKey:MWAllowAudio];
    sessionTransfers = transferPreferences();
}
static NSUInteger allowedTransfers(void) {
    return sessionTransfers & transferPreferences();
}

static int output = -1;
static dispatch_queue_t writer;
static atomic_int queued;
static atomic_bool ended;
static double heartbeat;
static _Atomic(MWSessionPhase) phase;
static BOOL canWait;
static BOOL allowLogin;
static double handoffDeadline;
static MWLoginScreen *loginScreen;
static BOOL loginEnabled(void) {
    return allowLogin && MWDesktopAllowed && [NSUserDefaults.standardUserDefaults boolForKey:MWAllowLogin];
}
BOOL congested(void) {
    return phase != MWStreaming || queued > 5 * 1024 * 1024 || ended;
}
typedef NS_ENUM(int, MWDelivery) { MWStatus, MWDesktopData, MWWindowData, MWLoginData };
static BOOL deliverable(MWDelivery kind) {
    return kind == MWStatus || (kind == MWDesktopData && phase == MWStreaming) ||
           (kind == MWWindowData && phase == MWStreaming && syncingWindows()) ||
           (kind == MWLoginData && phase == MWWaitingForUnlock);
}
static BOOL enqueueChecked(NSData *data, MWDelivery kind, BOOL (^valid)(void)) {
    if (ended || !deliverable(kind) || (kind != MWStatus && queued > 10 * 1024 * 1024) ||
        !data.length || output < 0)
        return NO;
    atomic_fetch_add(&queued, (int)data.length);
    dispatch_async(writer, ^{
        // Discard queued frames and catalog events when the screen locks.
        if (!ended && deliverable(kind) && (!valid || valid()) && !ioWrite(output, data.bytes, data.length))
            ended = YES;
        atomic_fetch_sub(&queued, (int)data.length);
    });
    return YES;
}
static BOOL enqueue(NSData *data, MWDelivery kind) {
    return enqueueChecked(data, kind, nil);
}
BOOL sendLoginVideo(NSData *data, BOOL (^valid)(void)) {
    return valid && queued <= 5 * 1024 * 1024 && enqueueChecked(data, MWLoginData, valid);
}
BOOL sendPacket(NSData *data) {
    if (data.length < sizeof(MWHeader))
        return NO;
    const MWHeader *h = data.bytes;
    return enqueue(data, h->kind != MWControl && h->wid != MWDesktopID ? MWWindowData : MWDesktopData);
}
void notifyClient(NSDictionary *d) {
    NSString *event = d[@"event"];
    BOOL mirror = [d[@"syncWindows"] isEqual:@YES] || [event isEqual:@"menus"] || [event isEqual:@"dockIcon"] ||
                  [event isEqual:@"candidates"] || [event isEqual:@"appAudio"];
    enqueue(message(d), mirror ? MWWindowData : MWDesktopData);
}
static void stopSharing(void) {
    handoffDeadline = 0;
    MWEndUnlockHandoff();
    transfers = nil;
    endCatalog();
    releaseInput();
    shutdownDisplays();
}
static void finish(void) {
    ended = YES;
    loginScreen = nil;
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
    NSString *submitted = loginScreen.submittedTicket;
    loginScreen = nil;
    if (next == MWRefused) {
        finish();
    } else if (next == MWWaitingForUnlock) {
        stopSharing();
        enqueue(message(@{@"event" : @"locked", @"loginView" : @(loginEnabled()),
                          @"loginVideo" : @(loginEnabled())}), MWStatus);
    } else {
        enqueue(message(submitted ? @{@"event":@"unlocked", @"submittedTicket":submitted} :
                                    @{@"event":@"unlocked"}), MWStatus);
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
        allowLogin = canWait && [d[@"loginView"] isEqual:@YES] && [d[@"loginVideo"] isEqual:@YES] &&
                     [NSUserDefaults.standardUserDefaults boolForKey:MWAllowLogin];
        phase = beginSession(sc && ax, lock < 0, locked, canWait);
        enqueue(message(@{
            @"event" : @"hello",
            @"v" : @(MWProtocolVersion),
            @"sc" : @(sc),
            @"ax" : @(ax),
            @"locked" : @(locked),
            @"busy" : @(lock < 0),
            @"transfer" : @(phase == MWStreaming ? allowedTransfers() : 0),
            @"windowSync" : @YES,
            @"appAudio" : @(phase == MWStreaming && MWAudioAllowed),
            @"holding" : @(phase == MWWaitingForUnlock),
            @"unlockAccount" : loginEnabled() ? NSUserName() : @"",
            @"loginVideo" : @(loginEnabled()),
            @"loginView" : @(phase == MWWaitingForUnlock && loginEnabled())
        }), MWStatus);
        if (phase == MWRefused) {
            later(.3, ^{
                finish();
            });
            return;
        }
        heartbeat = now();
        if (phase == MWStreaming) {
            if (loginEnabled())
                handoffDeadline = now() + 3;
            startCatalog(!d[@"syncWindows"] || [d[@"syncWindows"] isEqual:@YES]);
        }
        return;
    }
    if ([op isEqual:@"bye"]) {
        finish();
        return;
    }
    checkSession();
    if (phase != MWStreaming && phase != MWWaitingForUnlock)
        return;
    if ([op isEqual:@"unlockHandoff"]) {
        if (phase == MWStreaming && now() < handoffDeadline && loginEnabled() &&
            AXIsProcessTrusted() && CGPreflightScreenCaptureAccess())
            MWBeginUnlockHandoff();
        handoffDeadline = 0;
        return;
    }
    if ([op isEqual:@"ping"]) {
        heartbeat = now();
        if (queued < 1024 * 1024)
            enqueue(message(@{@"event" : @"pong"}), MWStatus);
        return;
    }
    if (MWLoginCommand(op)) {
        if (phase != MWWaitingForUnlock || !loginEnabled() || !AXIsProcessTrusted() ||
            !CGPreflightScreenCaptureAccess()) {
            loginScreen = nil;
            return;
        }
        if (!loginScreen && [op isEqual:@"loginFrame"])
            loginScreen = [MWLoginScreen new];
        [loginScreen handle:d reply:^(NSDictionary *packet) {
            checkSession();
            if (phase == MWWaitingForUnlock && loginEnabled() && queued < 1024 * 1024)
                enqueue(message(packet), MWLoginData);
        }];
        return;
    }
    if (phase == MWStreaming && [op isEqual:@"transfer"]) {
        if (!transfers)
            transfers = [[MWTransferServer alloc] initWithHome:NSFileManager.defaultManager.homeDirectoryForCurrentUser
                                                          read:^{ return MWReadClipboard(); }
                                                         write:^BOOL(NSString *text) { return MWWriteClipboard(text); }];
        NSDictionary *reply = [transfers handle:d allowed:allowedTransfers() time:now()];
        if (reply)
            notifyClient(reply);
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
        [transfers expireAt:now()];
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
    NSArray *keys = @[ MWShareDesktop, MWAllowLogin, MWAllowAudio, MWAllowText, MWAllowFiles ];
    NSArray *names = @[ @"同时共享主屏桌面和 Dock", @"允许查看系统锁屏并用键盘解锁（需共享主屏）",
                        @"允许收听当前应用的声音（包括该应用的其他窗口）",
                        @"允许手动传送纯文本剪贴板（16 KiB）", @"允许手动传送单个文件（1 MiB）" ];
    NSMutableArray<NSButton *> *boxes = [NSMutableArray array];
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSButton *box = [NSButton checkboxWithTitle:names[i] target:nil action:nil];
        box.state = [prefs boolForKey:keys[i]] ? NSControlStateValueOn : NSControlStateValueOff;
        [boxes addObject:box];
    }
    NSStackView *stack = [NSStackView stackViewWithViews:boxes];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 7;
    [stack addArrangedSubview:[NSTextField labelWithString:@"排除应用（Bundle ID，多个用逗号分隔）"]];
    NSTextField *excluded = [NSTextField textFieldWithString:[prefs stringForKey:MWExcludedBundleIDs] ?: @""];
    excluded.placeholderString = @"例如 com.apple.mail, com.apple.Messages";
    excluded.lineBreakMode = NSLineBreakByClipping;
    excluded.usesSingleLineMode = YES;
    [excluded setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    [stack addArrangedSubview:excluded];
    [excluded.widthAnchor constraintEqualToConstant:405].active = YES;
    NSTextField *hint = [NSTextField wrappingLabelWithString:
        @"点「完成」后下次连接生效。设置排除项时暂停整个主屏共享，仍可看到其他应用中的引用内容。文件接收和发送目录为 ~/MacWeave/Inbox 和 ~/MacWeave/Outbox。"];
    hint.textColor = NSColor.secondaryLabelColor;
    hint.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    hint.preferredMaxLayoutWidth = 405;
    [stack addArrangedSubview:hint];
    [hint.widthAnchor constraintEqualToConstant:405].active = YES;
    stack.frame = (NSRect){NSZeroPoint, stack.fittingSize};
    a.accessoryView = stack;
    BOOL ax = AXIsProcessTrusted(), sc = CGPreflightScreenCaptureAccess();
    [a addButtonWithTitle:@"完成"];
    [a addButtonWithTitle:sc ? @"录屏已允许" : @"设置录屏…"];
    [a addButtonWithTitle:ax ? @"辅助功能已允许" : @"设置辅助功能…"];
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse reply = a.runModal;
    while (reply == NSAlertFirstButtonReturn) {
        NSArray *ids = MWParseExclusions(excluded.stringValue);
        if (ids) {
            [prefs setObject:[ids componentsJoinedByString:@", "] forKey:MWExcludedBundleIDs];
            for (NSUInteger i = 0; i < keys.count; i++)
                [prefs setBool:boxes[i].state == NSControlStateValueOn forKey:keys[i]];
            break;
        }
        a.informativeText = @"排除列表有误。请填写完整的应用 Bundle ID，例如 com.apple.mail。";
        [excluded selectText:nil];
        reply = a.runModal;
    }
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
        loadPolicy();
        run([NSString stringWithUTF8String:argv[2]]);
        [NSApp run];
        [NSProcessInfo.processInfo endActivity:activity];
        return 0;
    }
}
