#import "LoginWindow.h"
#import "AutoUnlock.h"
#import "Windows.h"
#import "Login.h"
#import <Carbon/Carbon.h>
#import "VideoSurface.h"
#import "VideoSize.h"

// The macOS login UI is rendered by the other Mac. There is no local password field.
static uint32_t nextEpoch;
@implementation MWLoginWindow {
    __weak Link *connection;
    NSView *screenImage;
    AVSampleBufferDisplayLayer *player;
    uint32_t epoch, samples, displayed;
    unsigned restarts;
    NSDictionary *pending;
    double lastFrame, firstFrame, reported;
    NSTextField *hint;
    NSButton *keyboard;
    NSString *view, *ticket;
    double requested, fresh, nextRequest;
    BOOL armed;
    MWAutoUnlock *automatic;
    double expires, submitAt, sentAt;
    NSString *manualReason, *submittedTicket;
}
- (instancetype)initWithLink:(Link *)link target:(id)target {
    self = [super initWithContentRect:NSMakeRect(0, 0, 1024, 640)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                              backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    connection = link;
    self.title = @"MacWeave · 远程 Mac 锁屏";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.sharingType = NSWindowSharingNone;
    self.contentMinSize = NSMakeSize(780, 420);
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace;
    screenImage = [[NSView alloc] initWithFrame:NSMakeRect(0, 64, 1024, 576)];
    player = MWAttachPlayer(screenImage, YES);
    screenImage.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    screenImage.wantsLayer = YES;
    screenImage.layer.backgroundColor = NSColor.blackColor.CGColor;
    [self.contentView addSubview:screenImage];
    hint = [NSTextField wrappingLabelWithString:@"正在请求远程 Mac 的锁屏画面…"];
    hint.frame = NSMakeRect(18, 9, 706, 40);
    hint.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [self.contentView addSubview:hint];
    NSButton *disconnect = [NSButton buttonWithTitle:@"断开连接" target:target action:@selector(stop:)];
    disconnect.frame = NSMakeRect(732, 15, 130, 34);
    disconnect.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    [self.contentView addSubview:disconnect];
    keyboard = [NSButton buttonWithTitle:@"启用键盘" target:self action:@selector(toggle:)];
    keyboard.frame = NSMakeRect(867, 15, 140, 34);
    keyboard.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    keyboard.enabled = NO;
    [self.contentView addSubview:keyboard];
    [self center];
    return self;
}
- (BOOL)activeViewer {
    return NSApp.active && self.keyWindow && self.visible && !self.miniaturized && !isLocked();
}
- (BOOL)hasVideo {
    return player.readyForDisplay && MWLoginFresh(lastFrame, now());
}
- (void)present:(CMSampleBufferRef)sample epoch:(uint32_t)generation sequence:(uint32_t)sequence {
    if (!view || epoch != generation || sequence <= displayed || ![self activeViewer])
        return;
    CVImageBufferRef image = sample ? CMSampleBufferGetImageBuffer(sample) : NULL;
    if (!image || CVPixelBufferGetWidth(image) > MWLoginWidth || CVPixelBufferGetHeight(image) > MWLoginHeight ||
        !MWPresentVideo(screenImage, player, sample)) {
        if (!sentAt)
            [self restartVideo];
        return;
    }
    displayed = sequence;
    lastFrame = now();
    if (!samples++)
        firstFrame = lastFrame;
    // Transient diagnostics only. Count submissions, never store the frames.
    if (lastFrame - reported >= .4 && lastFrame > firstFrame) {
        reported = lastFrame;
        hint.accessibilityHelp = [NSString stringWithFormat:@"HEVC %zu × %zu · %u 帧 · %.2f s · %.1f fps",
            CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image), samples, lastFrame - firstFrame,
            (samples - 1) / (lastFrame - firstFrame)];
    }
}
- (void)prepareAutoUnlock:(MWAutoUnlock *)option {
    if ([option matches:connection.unlockBinding]) {
        automatic = option;
        expires = now() + 10;
    }
}
- (void)manualOnly:(NSString *)reason {
    automatic = nil;
    submittedTicket = nil;
    expires = submitAt = sentAt = 0;
    manualReason = reason;
    keyboard.title = @"启用键盘";
    if (reason)
        hint.stringValue = reason;
}
// A viewer receives at most one opportunity, on an explicit foreground connection.
// Losing focus, cancelling, losing the ticket or starting manual input retires it.
- (void)offerAutoUnlock:(BOOL)available {
    if (sentAt) {
        keyboard.enabled = NO;
        hint.stringValue = @"已提交一次，正在等待远程 Mac 确认解锁…";
        return;
    }
    if (!available || ![automatic matches:connection.unlockBinding] || now() + (submitAt ? 0 : 3) >= expires) {
        [self manualOnly:@"未确认可用的 ABC 或美式键盘及安全输入状态，本次请手动解锁。"];
        return;
    }
    if (!submitAt)
        submitAt = now() + 3;
    keyboard.title = @"取消自动解锁";
    if (now() < submitAt) {
        hint.stringValue = [NSString stringWithFormat:@"%.0f 秒后使用本机钥匙串自动解锁。按 Esc 可取消。",
                                                       ceil(submitAt - now())];
        return;
    }
    BOOL sent = [automatic attempt:connection.unlockBinding submit:^BOOL(const MWLoginStroke *keys, size_t count) {
        Link *link = self->connection;
        if (!link || ![self activeViewer] || !self->ticket || !self->view || !self->keyboard.enabled ||
            self->armed || ![self hasVideo] || now() >= self->expires || !MWLoginFresh(self->fresh, now()))
            return NO;
        for (size_t i = 0; i <= count; i++) {
            MWLoginStroke key = i == count ? (MWLoginStroke){36, 0} : keys[i];
            [link post:@{@"op":@"loginPress", @"view":self->view, @"ticket":self->ticket, @"automatic":@YES,
                         @"code":@(key.code), @"flags":@(key.flags)}];
        }
        return YES;
    }];
    updateMenus();
    if (!sent) {
        [self manualOnly:@"钥匙串或锁屏状态不可用，自动解锁已暂停。请手动解锁。"];
        return;
    }
    sentAt = now();
    submittedTicket = ticket;
    keyboard.enabled = NO;
    keyboard.title = @"已提交";
    hint.stringValue = @"已提交一次，正在等待远程 Mac 确认解锁…";
}
- (void)disarm {
    if (armed) {
        DisableSecureEventInput(); // Balance only our own successful EnableSecureEventInput.
        armed = NO;
    }
    keyboard.title = @"启用键盘";
}
- (void)clear:(NSString *)message {
    [self disarm];
    [player flushAndRemoveImage];
    hint.accessibilityHelp = nil;
    lastFrame = firstFrame = reported = samples = displayed = 0;
    pending = nil;
    keyboard.enabled = NO;
    ticket = nil;
    fresh = 0;
    hint.stringValue = message;
}
- (void)stop {
    [self manualOnly:nil];
    if (view)
        [connection post:@{@"op":@"loginEnd", @"view":view}];
    view = nil;
    requested = nextRequest = 0;
    [self clear:@"已暂停。切回此窗口后重新获取锁屏画面。"];
}
- (void)restartVideo {
    [self stop];
    if (++restarts > 2)
        hint.stringValue = @"系统暂未提供可用的锁屏视频。切回此窗口重试，或关闭窗口继续等待。";
    else {
        hint.stringValue = @"画面已过期，已停止输入。正在重新请求…";
        nextRequest = now() + .4;
    }
}
- (void)becomeKeyWindow {
    restarts = 0;
    [super becomeKeyWindow];
}
- (void)resignKeyWindow {
    [self stop];
    [super resignKeyWindow];
}
- (void)close {
    [self stop];
    [super close];
}
- (void)tick {
    if (![self activeViewer]) {
        if (view || automatic)
            [self stop];
        return;
    }
    if (restarts > 2)
        return;
    // A submitted login waits for the authenticated response, even if the
    // login UI stops producing frames as the system returns to the desktop.
    if (sentAt) {
        if (now() - sentAt < 8) {
            if (lastFrame && !MWLoginFresh(lastFrame, now()))
                [self clear:@"已提交一次，正在等待远程 Mac 确认解锁…"];
            return;
        }
        [self stop];
        [self manualOnly:@"未确认解锁，自动解锁已暂停。请先清空远端输入框，再手动解锁。"];
    }
    if ((fresh && !MWLoginFresh(fresh, now())) || (requested && !MWLoginFresh(requested, now())) ||
        (lastFrame && !MWLoginFresh(lastFrame, now()))) {
        [self restartVideo];
        return;
    }
    if (pending) {
        [self receiveLogin:pending];
        return;
    }
    if (requested || now() < nextRequest)
        return;
    if (!view) {
        view = NSUUID.UUID.UUIDString;
        epoch = ++nextEpoch;
        if (!epoch)
            epoch = ++nextEpoch;
    }
    requested = now();
    [connection post:@{@"op":@"loginFrame", @"view":view, @"epoch":@(epoch), @"wake":@(restarts == 0)}];
}
- (void)receiveLogin:(NSDictionary *)packet {
    if ([packet[@"event"] isEqual:@"unlocked"] && [submittedTicket isEqual:packet[@"submittedTicket"]] &&
        sentAt && now() - sentAt < 8 && [self activeViewer]) {
        [automatic confirmed];
        _autoUnlockConfirmed = YES;
        updateMenus();
        [self manualOnly:nil];
        return;
    }
    if (![view isEqual:packet[@"view"]] || ![self activeViewer])
        return;
    if ([packet[@"event"] isEqual:@"loginStopped"]) {
        [self stop];
        return;
    }
    if (![packet[@"event"] isEqual:@"loginFrame"] || !requested || MWLoginEpoch(packet[@"epoch"]) != epoch)
        return;
    uint32_t required = MWLoginEpoch(packet[@"sequence"]);
    if (required && (displayed < required || !player.readyForDisplay) && MWLoginFresh(requested, now())) {
        pending = packet;
        return;
    }
    pending = nil;
    double sent = requested;
    requested = 0;
    nextRequest = now() + .2;
    if ([packet[@"result"] isEqual:@"expired"]) {
        [self restartVideo];
        return;
    }
    if (!required || !MWLoginUUID(packet[@"ticket"]) || !MWLoginFresh(sent, now()) || ![self hasVideo]) {
        if (automatic && !sentAt && (submitAt || now() >= expires))
            [self manualOnly:nil];
        if (fresh)
            [self clear:@"已暂停输入，正在重新确认锁屏画面…"];
        else if (!sentAt)
            hint.stringValue = [packet[@"result"] isEqual:@"asleep"] ? @"正在唤醒远程显示器…"
                : @"正在等待系统提供锁屏视频，已禁止输入。可关闭此窗口继续等待解锁。";
        return;
    }
    fresh = sent;
    ticket = packet[@"ticket"];
    keyboard.enabled = [packet[@"keyboard"] isEqual:@YES];
    if (automatic && (sentAt || keyboard.enabled)) {
        [self offerAutoUnlock:[packet[@"autoInput"] isEqual:@YES]];
        return;
    }
    if (!keyboard.enabled) {
        if (submitAt)
            [self manualOnly:nil];
        [self disarm];
        hint.stringValue = @"仅查看。尚未确认系统处于安全输入状态。";
    } else if (!armed) {
        hint.stringValue = manualReason ?: @"仅在看清远端系统密码框后启用键盘。请核对键盘布局。\n不支持粘贴，关闭此窗口可继续等待解锁。";
    }
}
- (void)toggle:(id)sender {
    if (automatic) {
        [self manualOnly:@"已取消本次自动解锁。可启用键盘手动输入。"];
        return;
    }
    if (armed) {
        [self disarm];
        hint.stringValue = @"键盘已停用。";
        return;
    }
    if (![self activeViewer] || !ticket || ![self hasVideo] || !keyboard.enabled || !MWLoginFresh(fresh, now()))
        return;
    if (EnableSecureEventInput() != noErr) {
        hint.stringValue = @"本机无法开启安全输入，键盘已停用。";
        return;
    }
    armed = YES;
    keyboard.title = @"停用键盘";
    hint.stringValue = @"键盘已连接到远端系统锁屏。按回车提交，按 Esc 停止输入。\n如看不到输入反馈，请立即停止。";
}
- (void)sendEvent:(NSEvent *)e {
    if (automatic && !sentAt && e.type == NSEventTypeKeyDown && e.keyCode == 53) {
        [self toggle:nil];
        return;
    }
    if (armed && e.type == NSEventTypeKeyDown) {
        if (e.keyCode == 53 || ![self activeViewer] || !ticket || ![self hasVideo] || !MWLoginFresh(fresh, now())) {
            [self disarm];
            return;
        }
        NSUInteger flags = e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask &
                           ~NSEventModifierFlagNumericPad;
        if (!e.isARepeat && MWLoginKey(@(e.keyCode), @(flags))) {
            [connection post:@{@"op":@"loginPress", @"view":view, @"ticket":ticket,
                               @"code":@(e.keyCode), @"flags":@(flags)}];
            if (e.keyCode == 36 || e.keyCode == 76)
                [self disarm];
        }
        return;
    }
    [super sendEvent:e];
}
@end
