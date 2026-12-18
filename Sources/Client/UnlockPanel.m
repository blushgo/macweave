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

void MWEditAutoUnlock(MWAutoUnlock *option, MWEndpoint *endpoint, NSString *(^verifiedBinding)(void)) {
    if (isLocked() || !NSApp.active || NSApp.modalWindow)
        return;
    NSAlert *alert = [NSAlert new];
    if (option.enrolled) {
        alert.messageText = option.enabled ? @"关闭连接时自动解锁？" : @"自动解锁已暂停";
        alert.informativeText = @"仅删除 MacWeave 在本机钥匙串保存的远程登录密码。更换密码或目标 Mac 时，删除后可重新设置。";
        [alert addButtonWithTitle:@"取消"];
        [alert addButtonWithTitle:@"关闭并删除密码"];
        if ([alert runModal] == NSAlertSecondButtonReturn && ![option remove])
            notice(@"已停用，但钥匙串条目未能删除", @"请确认原钥匙串仍是默认钥匙串，解锁后从此菜单重试删除。");
        return;
    }
    NSString *binding = verifiedBinding();
    if (!binding) {
        notice(@"请先连接并确认远程 Mac", @"需要已验证主机身份的 SSH 连接、匹配的登录账号及已允许锁屏交互的新版 Host。");
        return;
    }
    alert.messageText = @"连接时自动解锁";
    alert.informativeText = [NSString stringWithFormat:
        @"远端账号　%@@%@\n\n登录密码保存在本机钥匙串。下次主动连接时，如果远程 Mac 已锁屏，将自动提交一次。"
        @"任何能操作这台已解锁 Mac 的人都可能进入远端桌面。请只在双方都可信时开启。\n\n"
        @"请确认锁屏使用 ABC 或美式布局，密码为 1–128 个可打印 ASCII 字符。", endpoint.user, endpoint.address];
    [alert addButtonWithTitle:@"保存到钥匙串并开启"];
    [alert addButtonWithTitle:@"取消"];
    NSSecureTextField *first = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 61, 360, 25)];
    NSSecureTextField *again = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 29, 360, 25)];
    first.accessibilityLabel = first.placeholderString = @"远程 Mac 登录密码";
    again.accessibilityLabel = again.placeholderString = @"再次输入以确认";
    NSTextField *warning = [NSTextField labelWithString:@""];
    warning.frame = NSMakeRect(0, 0, 360, 22);
    warning.textColor = NSColor.systemRedColor;
    NSView *fields = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 88)];
    [fields addSubview:first];
    [fields addSubview:again];
    [fields addSubview:warning];
    alert.accessoryView = fields;
    alert.window.sharingType = NSWindowSharingNone;
    alert.window.restorable = NO;
    alert.window.initialFirstResponder = first;
    BOOL failed = NO;
    while ([alert runModal] == NSAlertFirstButtonReturn) {
        if (![binding isEqual:verifiedBinding()] || isLocked() || !NSApp.active) {
            failed = YES;
            break;
        }
        if (![first.stringValue isEqualToString:again.stringValue]) {
            warning.stringValue = @"两次输入不一致，请重新确认。";
            again.stringValue = @"";
            continue;
        }
        uint8_t bytes[MWPasswordLimit];
        NSUInteger length = first.stringValue.length;
        BOOL valid = length && length <= sizeof bytes;
        for (NSUInteger i = 0; valid && i < length; i++) {
            unichar c = [first.stringValue characterAtIndex:i];
            valid = c >= 32 && c <= 126;
            bytes[i] = (uint8_t)c;
        }
        if (valid)
            failed = ![option enroll:binding bytes:bytes count:length];
        MWClearBytes(bytes, sizeof bytes);
        if (valid)
            break;
        warning.stringValue = @"仅支持 1–128 个英文字母、数字、半角符号和空格。";
    }
    first.stringValue = again.stringValue = @"";
    if (failed)
        notice(@"未开启自动解锁", @"请检查连接和本机钥匙串是否可用。");
}
