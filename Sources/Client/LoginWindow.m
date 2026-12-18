#import "LoginWindow.h"
#import "Login.h"
#import <Carbon/Carbon.h>
#import <ImageIO/ImageIO.h>

// The macOS login UI is rendered by the other Mac. There is no local password field.
static NSImage *loginImage(id encoded) {
    if (![encoded isKindOfClass:NSString.class] || [encoded length] > MWLoginJPEGMax * 2)
        return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!data.length || data.length > MWLoginJPEGMax)
        return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source)
        return nil;
    NSImage *result = nil;
    if ([(__bridge NSString *)CGImageSourceGetType(source) isEqual:@"public.jpeg"]) {
        NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
        NSInteger width = [p[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue];
        NSInteger height = [p[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue];
        if (width > 0 && width <= 1440 && height > 0 && height <= 900) {
            CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
            if (image) {
                result = [[NSImage alloc] initWithCGImage:image size:NSMakeSize(width, height)];
                CGImageRelease(image);
            }
        }
    }
    CFRelease(source);
    return result;
}

@implementation MWLoginWindow {
    __weak Link *connection;
    NSImageView *screenImage;
    NSTextField *hint;
    NSButton *keyboard;
    NSString *view, *ticket;
    double requested, fresh, nextRequest;
    BOOL armed;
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
    screenImage = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 64, 1024, 576)];
    screenImage.imageScaling = NSImageScaleProportionallyUpOrDown;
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
- (void)disarm {
    if (armed) {
        DisableSecureEventInput(); // Balance only our own successful EnableSecureEventInput.
        armed = NO;
    }
    keyboard.title = @"启用键盘";
}
- (void)clear:(NSString *)message {
    [self disarm];
    screenImage.image = nil;
    keyboard.enabled = NO;
    ticket = nil;
    fresh = 0;
    hint.stringValue = message;
}
- (void)stop {
    if (view)
        [connection post:@{@"op":@"loginEnd", @"view":view}];
    view = nil;
    requested = nextRequest = 0;
    [self clear:@"已暂停。切回此窗口后重新获取锁屏画面。"];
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
        if (view)
            [self stop];
        return;
    }
    if ((fresh && !MWLoginFresh(fresh, now())) || (requested && now() - requested > 3)) {
        [self stop];
        hint.stringValue = @"画面已过期，已停止输入。正在重新请求…";
    }
    if (requested || now() < nextRequest)
        return;
    if (!view)
        view = NSUUID.UUID.UUIDString;
    requested = now();
    [connection post:@{@"op":@"loginFrame", @"view":view}];
}
- (void)receiveLogin:(NSDictionary *)packet {
    if (![view isEqual:packet[@"view"]] || ![self activeViewer])
        return;
    if ([packet[@"event"] isEqual:@"loginStopped"]) {
        [self stop];
        return;
    }
    if (![packet[@"event"] isEqual:@"loginFrame"] || !requested)
        return;
    double sent = requested;
    requested = 0;
    nextRequest = now() + .2;
    NSImage *image = loginImage(packet[@"jpeg"]);
    if (!image || !MWLoginUUID(packet[@"ticket"]) || !MWLoginFresh(sent, now())) {
        [self clear:[packet[@"result"] isEqual:@"asleep"] ? @"正在唤醒远程显示器…"
            : @"系统暂未提供可用的锁屏画面，已禁止输入。可关闭此窗口继续等待解锁。"];
        nextRequest = now() + .9;
        return;
    }
    fresh = sent;
    ticket = packet[@"ticket"];
    screenImage.image = image;
    keyboard.enabled = [packet[@"keyboard"] isEqual:@YES];
    if (!keyboard.enabled) {
        [self disarm];
        hint.stringValue = @"仅查看。尚未确认系统处于安全输入状态。";
    } else if (!armed) {
        hint.stringValue = @"仅在看清远端系统密码框后启用键盘。请核对键盘布局。\n不支持粘贴，关闭此窗口可继续等待解锁。";
    }
}
- (void)toggle:(id)sender {
    if (armed) {
        [self disarm];
        hint.stringValue = @"键盘已停用。";
        return;
    }
    if (![self activeViewer] || !ticket || !keyboard.enabled || !MWLoginFresh(fresh, now()))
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
    if (armed && e.type == NSEventTypeKeyDown) {
        if (e.keyCode == 53 || ![self activeViewer] || !ticket || !MWLoginFresh(fresh, now())) {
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
