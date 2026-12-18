#import <AppKit/AppKit.h>
#import "AutoUnlock.h"
#import "Endpoint.h"
#import "Platform.h"
#import "UnlockPanel.h"

static void notice(NSString *message, NSString *detail) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    alert.informativeText = detail;
    [alert runModal];
}

@interface MWUnlockPanel : NSPanel <NSTextFieldDelegate>
- (instancetype)initWithEndpoint:(MWEndpoint *)endpoint removing:(BOOL)removing paused:(BOOL)paused;
- (BOOL)saveTo:(MWAutoUnlock *)option binding:(NSString *)binding;
@end

@implementation MWUnlockPanel {
    NSSecureTextField *first, *again;
    NSTextField *feedback;
    NSButton *primary;
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame size:(CGFloat)size secondary:(BOOL)secondary {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = [NSFont systemFontOfSize:size weight:NSFontWeightRegular];
    label.textColor = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    label.frame = frame;
    [self.contentView addSubview:label];
    return label;
}

- (NSSecureTextField *)field:(NSString *)title y:(CGFloat)y {
    [self label:title frame:NSMakeRect(28, y + 6, 76, 22) size:14 secondary:NO];
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(110, y, 326, 34)];
    field.controlSize = NSControlSizeLarge;
    field.font = [NSFont systemFontOfSize:15];
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.accessibilityLabel = title;
    field.delegate = self;
    [self.contentView addSubview:field];
    return field;
}

- (instancetype)initWithEndpoint:(MWEndpoint *)endpoint removing:(BOOL)removing paused:(BOOL)paused {
    CGFloat height = removing ? 224 : 368;
    self = [super initWithContentRect:NSMakeRect(0, 0, 464, height)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                              backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    self.title = removing ? (paused ? @"自动解锁已暂停" : @"关闭自动解锁？") : @"连接时自动解锁";
    self.titlebarAppearsTransparent = YES;
    self.titleVisibility = NSWindowTitleHidden;
    self.movableByWindowBackground = YES;
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.sharingType = NSWindowSharingNone;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    icon.frame = NSMakeRect(22, height - 80, 60, 60);
    icon.accessibilityElement = NO;
    [self.contentView addSubview:icon];
    NSTextField *heading = [self label:self.title frame:NSMakeRect(94, height - 50, 344, 28) size:20 secondary:NO];
    heading.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    NSString *target = endpoint ? [NSString stringWithFormat:@"%@@%@", endpoint.user, endpoint.address]
                                : @"MacWeave · 本机钥匙串";
    NSTextField *account = [self label:target frame:NSMakeRect(94, height - 74, 344, 20) size:13 secondary:YES];
    account.maximumNumberOfLines = 1;
    account.lineBreakMode = NSLineBreakByTruncatingMiddle;
    account.toolTip = target;

    if (removing) {
        [self label:@"将从本机钥匙串中删除已保存的密码。\n远程 Mac 的登录密码保持不变，下次连接时请手动解锁。"
              frame:NSMakeRect(28, 71, 408, 58) size:14 secondary:NO];
    } else {
        [self label:@"连接已锁屏的 Mac 时，3 秒后会自动尝试解锁一次。"
              frame:NSMakeRect(28, 238, 408, 40) size:14 secondary:NO];
        first = [self field:@"登录密码" y:207];
        again = [self field:@"确认密码" y:161];
        self.initialFirstResponder = first;
        first.nextKeyView = again;
        feedback = [self label:@"" frame:NSMakeRect(28, 127, 408, 23) size:12 secondary:YES];
        [self showError:nil];
        NSImage *shield = [NSImage imageWithSystemSymbolName:@"lock.shield" accessibilityDescription:nil];
        NSImageView *mark = [NSImageView imageViewWithImage:shield];
        mark.frame = NSMakeRect(27, 100, 21, 21);
        mark.contentTintColor = NSColor.secondaryLabelColor;
        mark.accessibilityElement = NO;
        [self.contentView addSubview:mark];
        [self label:@"密码保存在本机钥匙串。请仅在可信设备上开启。\n能操作本机的人也可能解锁远程 Mac。"
              frame:NSMakeRect(56, 76, 380, 44) size:13 secondary:NO];
    }
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    line.frame = NSMakeRect(28, 66, 408, 1);
    [self.contentView addSubview:line];
    primary = [NSButton buttonWithTitle:removing ? @"关闭并删除密码" : @"保存到钥匙串并开启"
                                 target:self action:@selector(finish:)];
    NSButton *cancel = [NSButton buttonWithTitle:@"取消" target:self action:@selector(finish:)];
    primary.controlSize = cancel.controlSize = NSControlSizeLarge;
    primary.hasDestructiveAction = removing;
    CGFloat width = MAX(primary.fittingSize.width + 12, 140);
    primary.frame = NSMakeRect(440 - width, 14, width, 38);
    cancel.frame = NSMakeRect(342 - width, 14, 92, 38);
    cancel.keyEquivalent = @"\e";
    if (!removing) {
        primary.keyEquivalent = @"\r";
        primary.enabled = NO;
    } else {
        primary.attributedTitle = [[NSAttributedString alloc] initWithString:primary.title attributes:@{
            NSForegroundColorAttributeName:NSColor.systemRedColor, NSFontAttributeName:primary.font
        }];
        self.initialFirstResponder = cancel;
    }
    [self.contentView addSubview:cancel];
    [self.contentView addSubview:primary];
    [self center];
    return self;
}

- (void)showError:(NSString *)message {
    feedback.textColor = message ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
    feedback.stringValue = message ?: @"使用 ABC 或美式布局，支持 1–128 个英文字母、数字、半角符号或空格。";
    if (message)
        NSAccessibilityPostNotificationWithUserInfo(feedback, NSAccessibilityAnnouncementRequestedNotification,
            @{NSAccessibilityAnnouncementKey:message, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityHigh)});
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self showError:nil];
    primary.enabled = first.stringValue.length && again.stringValue.length;
}

- (void)cancelOperation:(id)sender {
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

- (void)finish:(id)sender {
    if (sender != primary) {
        [self cancelOperation:sender];
        return;
    }
    if (first) {
        if (!first.stringValue.length || ![first.stringValue isEqualToString:again.stringValue]) {
            [self showError:@"两次输入的密码不一致，请重新确认。"];
            [again selectText:nil];
            return;
        }
        if (first.stringValue.length > MWPasswordLimit ||
            [first.stringValue rangeOfString:@"[^ -~]" options:NSRegularExpressionSearch].location != NSNotFound) {
            [self showError:@"请使用 1–128 个英文字母、数字、半角符号或空格。"];
            [first selectText:nil];
            return;
        }
    }
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (BOOL)saveTo:(MWAutoUnlock *)option binding:(NSString *)binding {
    uint8_t bytes[MWPasswordLimit];
    NSUInteger count = first.stringValue.length;
    BOOL valid = count && count <= sizeof bytes && [first.stringValue isEqualToString:again.stringValue];
    for (NSUInteger i = 0; valid && i < count; i++) {
        unichar c = [first.stringValue characterAtIndex:i];
        valid = c >= 32 && c <= 126;
        bytes[i] = (uint8_t)c;
    }
    BOOL saved = valid && [option enroll:binding bytes:bytes count:count];
    MWClearBytes(bytes, sizeof bytes);
    return saved;
}

- (void)close {
    [self makeFirstResponder:nil];
    first.stringValue = again.stringValue = @"";
    [super close];
}
@end

void MWEditAutoUnlock(MWAutoUnlock *option, MWEndpoint *endpoint, NSString *(^verifiedBinding)(void)) {
    if (isLocked() || !NSApp.active || NSApp.modalWindow)
        return;
    BOOL removing = option.enrolled;
    NSString *binding = verifiedBinding();
    if (!removing && !binding) {
        notice(@"请先连接并确认远程 Mac", @"需要已验证主机身份的 SSH 连接、匹配的登录账号及已允许锁屏交互的新版 Host。");
        return;
    }
    // A disconnected or changed host must never be labelled as the saved account.
    MWEndpoint *target = !removing || [option matches:binding] ? endpoint : nil;
    MWUnlockPanel *dialog = [[MWUnlockPanel alloc] initWithEndpoint:target removing:removing paused:!option.enabled];
    BOOL failed = NO;
    if ([NSApp runModalForWindow:dialog] == NSModalResponseOK && !isLocked() && NSApp.active) {
        if (removing)
            failed = ![option remove];
        else
            failed = ![binding isEqual:verifiedBinding()] || ![dialog saveTo:option binding:binding];
    }
    [dialog close];
    if (failed && removing)
        notice(@"已停用，但钥匙串条目未能删除", @"请确认原钥匙串仍是默认钥匙串，解锁后从此菜单重试删除。");
    else if (failed)
        notice(@"未开启自动解锁", @"请检查连接和本机钥匙串是否可用。");
}
