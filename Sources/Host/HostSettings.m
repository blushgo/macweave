#import "HostSettings.h"
#import "SettingsForm.h"
#import "SharingPolicy.h"
#import "Desktop.h"
#import "Login.h"
#import <ApplicationServices/ApplicationServices.h>

@interface MWHostPanel : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSStatusItem *indicator;
@property(nonatomic, copy) void (^stop)(void);
@end

@implementation MWHostPanel {
    NSArray<NSString *> *_keys;
    NSArray<NSSwitch *> *_switches;
    NSTextField *_excluded, *_notice;
    NSUserDefaults *_defaults;
    NSTimeInterval _connectedAt;
    NSMenuItem *_session, *_viewer, *_sharing;
}
- (void)privacy:(NSButton *)sender {
    NSString *section = sender.tag ? @"Privacy_Accessibility" : @"Privacy_ScreenCapture";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        [@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:section]]];
}
- (NSView *)permission:(NSString *)name allowed:(BOOL)allowed tag:(NSInteger)tag {
    NSButton *button = MWFormButton(@"系统设置…", self, @selector(privacy:));
    button.tag = tag;
    button.accessibilityLabel = [@"系统设置 · " stringByAppendingString:name];
    return MWFormRow(name, allowed ? @"已允许" : @"尚未允许，连接需要此权限。", button);
}
- (void)prepare:(NSUserDefaults *)defaults recording:(BOOL)recording control:(BOOL)control {
    _defaults = defaults;
    _keys = @[ MWShareDesktop, MWAllowLogin, MWAllowAudio, MWAllowText, MWAllowFiles ];
    NSMutableArray *rows = [NSMutableArray array], *controls = [NSMutableArray array];
    NSArray *titles = @[@"共享主屏桌面和程序坞", @"允许锁屏交互", @"允许收听应用声音", @"允许传送纯文本剪贴板", @"允许传送单个文件"];
    NSArray *notes = @[@"远程 Mac 可以操作主屏，也会看到桌面文件和通知。",
                       @"需共享主屏。允许查看系统锁屏并用键盘解锁。",
                       @"包括该应用其他窗口的声音。",
                       @"每次手动传送，最多 16 KiB。",
                       @"最多 1 MiB。目录为 ~/MacWeave 下的 Inbox 和 Outbox。"];
    for (NSUInteger i = 0; i < _keys.count; i++) {
        NSSwitch *toggle = MWFormSwitch([defaults boolForKey:_keys[i]], nil, NULL);
        [controls addObject:toggle];
        [rows addObject:MWFormRow(titles[i], notes[i], toggle)];
    }
    _switches = controls.copy;
    _excluded = [NSTextField textFieldWithString:[defaults stringForKey:MWExcludedBundleIDs] ?: @""];
    _excluded.placeholderString = @"com.apple.mail, com.apple.Messages";
    _excluded.usesSingleLineMode = YES;
    _excluded.lineBreakMode = NSLineBreakByClipping;
    _excluded.frame = NSMakeRect(0, 0, 310, 24);
    _notice = MWCaption(@"排除应用时暂停整个主屏共享。其他应用仍可能引用其内容。", YES, MWGroupWidth);
    NSButton *save = MWFormButton(@"完成", self, @selector(save:));
    save.keyEquivalent = @"\r";
    NSButton *cancel = MWFormButton(@"取消", self, @selector(cancel:));
    cancel.keyEquivalent = @"\e";
    NSView *buttons = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 32)];
    [save setFrameOrigin:NSMakePoint(MWGroupWidth - NSWidth(save.frame), 0)];
    [cancel setFrameOrigin:NSMakePoint(NSMinX(save.frame) - NSWidth(cancel.frame) - 6, 0)];
    [buttons addSubview:cancel];
    [buttons addSubview:save];
    NSView *form = MWForm(@[
        MWGroup(@"系统权限", @[[self permission:@"屏幕与系统音频录制" allowed:recording tag:0],
                               [self permission:@"辅助功能" allowed:control tag:1]]),
        MWGroup(@"共享与安全 · 保存后重新连接生效", rows),
        MWGroup(nil, @[MWFormRow(@"排除应用", @"多个 Bundle ID 用逗号分隔。", _excluded)]),
        _notice, buttons
    ]);
    _window = [[NSWindow alloc] initWithContentRect:form.bounds
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"MacWeave Host 设置";
    _window.restorable = NO;
    _window.releasedWhenClosed = NO;
    _window.tabbingMode = NSWindowTabbingModeDisallowed;
    _window.delegate = self;
    _window.contentView = form;
    [_window center];
}
- (void)show:(id)sender {
    if (!_window)
        [self prepare:NSUserDefaults.standardUserDefaults recording:CGPreflightScreenCaptureAccess()
              control:AXIsProcessTrusted()];
    [NSApp activateIgnoringOtherApps:YES];
    [_window makeKeyAndOrderFront:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    [self show:nil];
    return NO;
}
- (void)save:(id)sender {
    NSArray *ids = MWParseExclusions(_excluded.stringValue);
    if (!ids) {
        _notice.stringValue = @"排除列表有误。请填写完整的应用 Bundle ID，例如 com.apple.mail。";
        _notice.textColor = NSColor.systemRedColor;
        [_excluded selectText:nil];
        return;
    }
    [_defaults setObject:[ids componentsJoinedByString:@", "] forKey:MWExcludedBundleIDs];
    for (NSUInteger i = 0; i < _keys.count; i++)
        [_defaults setBool:_switches[i].state == NSControlStateValueOn forKey:_keys[i]];
    [_window close];
}
- (void)cancel:(id)sender { [_window close]; }
- (void)windowWillClose:(NSNotification *)note {
    _window = nil;
    if (!_indicator)
        [NSApp stop:nil];
}
- (void)disconnect:(id)sender {
    if (_stop)
        _stop();
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    NSUInteger seconds = (NSUInteger)(NSProcessInfo.processInfo.systemUptime - _connectedAt);
    _session.title = [NSString stringWithFormat:@"MacWeave Host · 已连接 %02lu:%02lu:%02lu",
                                                seconds / 3600, seconds / 60 % 60, seconds % 60];
    _viewer.title = MWViewerLabel.length ? [@"控制端（客户端自报） · " stringByAppendingString:MWViewerLabel]
                                         : @"控制端 · 未提供名称";
}
- (void)update:(NSString *)detail {
    if (!_indicator) {
        // One Host process serves one session. Lock and sharing changes keep the original start time.
        _connectedAt = NSProcessInfo.processInfo.systemUptime;
        _indicator = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        _indicator.button.image = [NSImage imageWithSystemSymbolName:@"display" accessibilityDescription:@"MacWeave Host"];
        _indicator.button.imagePosition = NSImageLeading;
        _indicator.button.title = @" MacWeave";
        NSMenu *menu = [NSMenu new];
        menu.autoenablesItems = NO;
        menu.delegate = self;
        _session = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
        _viewer = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
        _sharing = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
        _session.enabled = _viewer.enabled = _sharing.enabled = NO;
        [self menuNeedsUpdate:menu];
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:@"设置…" action:@selector(show:) keyEquivalent:@""].target = self;
        [menu addItemWithTitle:@"断开连接" action:@selector(disconnect:) keyEquivalent:@""].target = self;
        _indicator.menu = menu;
    }
    _sharing.title = detail;
    _indicator.button.toolTip = [@"MacWeave Host · " stringByAppendingString:detail];
}
@end

static MWHostPanel *panel;
static MWHostPanel *hostPanel(void) {
    if (!panel) {
        panel = [MWHostPanel new];
        NSApp.delegate = panel;
    }
    return panel;
}
void MWShowHostSettings(void) {
    [hostPanel() show:nil];
    [NSApp run];
}
void MWShowHostStatus(BOOL waiting, BOOL windows, BOOL desktop, void (^stop)(void)) {
    MWHostPanel *host = hostPanel();
    host.stop = stop;
    [host update:waiting ? @"已锁屏，等待解锁" :
        windows ? (desktop ? @"桌面和独立窗口" : @"仅独立窗口") :
                  (desktop ? @"仅桌面" : @"桌面与窗口均已关闭")];
}
