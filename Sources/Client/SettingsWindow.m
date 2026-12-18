#import "SettingsWindow.h"
#import "SettingsForm.h"
#import "Transfer.h"
#import "VideoProfile.h"

static NSArray *pages(void) {
    return @[@"通用", @"显示", @"窗口", @"键鼠", @"共享与安全"];
}
static NSTextField *valueLabel(NSString *value) {
    NSTextField *field = [NSTextField labelWithString:value];
    field.textColor = NSColor.secondaryLabelColor;
    [field sizeToFit];
    return field;
}
@implementation MWSettingsWindow {
    __weak id _target;
    NSUInteger _page;
    NSDictionary *_model;
}
- (instancetype)initWithTarget:(id)target {
    self = [super initWithContentRect:NSMakeRect(0, 0, MWFormWidth, 360)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                              backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    _target = target;
    self.title = @"MacWeave 设置";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
    NSToolbar *bar = [[NSToolbar alloc] initWithIdentifier:@"MacWeaveSettings"];
    bar.displayMode = NSToolbarDisplayModeIconAndLabel;
    bar.allowsUserCustomization = NO;
    bar.delegate = self;
    self.toolbarStyle = NSWindowToolbarStylePreference;
    self.toolbar = bar;
    bar.selectedItemIdentifier = pages().firstObject;
    [self center];
    return self;
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return pages(); }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return pages(); }
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar { return pages(); }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)name
 willBeInsertedIntoToolbar:(BOOL)flag {
    NSUInteger index = [pages() indexOfObject:name];
    if (index == NSNotFound)
        return nil;
    NSString *symbol = @[@"gearshape", @"display", @"macwindow.on.rectangle", @"keyboard", @"lock.shield"][index];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:name];
    item.label = name;
    item.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:name];
    item.target = self;
    item.action = @selector(selectPage:);
    return item;
}
- (void)selectPage:(NSToolbarItem *)sender {
    NSUInteger index = [pages() indexOfObject:sender.itemIdentifier];
    if (index == NSNotFound || index == _page)
        return;
    _page = index;
    self.toolbar.selectedItemIdentifier = sender.itemIdentifier;
    [self rebuild];
}
- (void)refresh:(NSDictionary *)model {
    if ([_model isEqual:model])
        return;
    _model = [model copy];
    [self rebuild];
}
- (BOOL)flag:(NSString *)name { return [_model[name] boolValue]; }
- (NSView *)toggle:(NSString *)title help:(NSString *)help key:(NSString *)key tag:(MWSetting)tag {
    NSSwitch *control = MWFormSwitch([self flag:key], _target, @selector(changeSetting:));
    if (tag == MWLockOnExit)
        control.enabled = ![_model[@"lockAvailable"] isEqual:@NO];
    if (tag == MWLaunch)
        control.enabled = ![_model[@"primary"] isEqual:@NO];
    control.tag = tag;
    return MWFormRow(title, help, control);
}
- (NSView *)choice:(NSString *)title tag:(MWSetting)tag values:(NSArray *)values
            labels:(NSArray *)labels key:(NSString *)key {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 186, 26) pullsDown:NO];
    // NSPopUpButton inherits NSButton but the selected item is not the field label.
    popup.accessibilityLabel = title;
    [popup addItemsWithTitles:labels];
    for (NSUInteger i = 0; i < values.count; i++)
        [popup itemAtIndex:i].representedObject = values[i];
    NSUInteger index = [values indexOfObject:_model[@"profile"][key]];
    [popup selectItemAtIndex:index == NSNotFound ? 0 : index];
    popup.tag = tag;
    popup.target = _target;
    popup.action = @selector(changeSetting:);
    return MWFormRow(title, nil, popup);
}
- (NSArray *)generalPage {
    NSButton *edit = MWFormButton(@"连接设置…", _target, @selector(settings:));
    edit.enabled = ![_model[@"canEdit"] isEqual:@NO] && ![self flag:@"connected"] && ![self flag:@"waiting"];
    NSButton *unlock = MWFormButton([self flag:@"enrolled"] ? @"管理…" : @"设置…", _target, @selector(editUnlock:));
    unlock.enabled = [self flag:@"enrolled"] || [self flag:@"canEnroll"];
    NSString *reason = [self flag:@"unlock"] ? @"已开启。主动连接并确认目标后，倒计时 3 秒再提交。"
        : [self flag:@"enrolled"] ? @"已暂停。请检查原有登记。"
        : unlock.enabled ? @"已关闭。开启后，登录密码将保存在本机钥匙串中。"
                         : @"已关闭。请先连接已允许锁屏交互的远程 Mac。";
    return @[
        MWGroup(@"远程 Mac", @[
            MWFormRow(_model[@"peer"] ?: @"尚未设置连接", edit.enabled ? @"使用已配对的 SSH 账号。" : @"断开连接后可编辑地址和用户名。", edit),
            MWFormRow(_model[@"state"] ?: @"未连接", @"关闭桌面会保留连接。", MWFormButton(@"主窗口", _target, @selector(status:)))
        ]),
        MWGroup(@"连接行为", @[
            [self toggle:@"打开 MacWeave 时连接" help:@"仅默认设备可在启动时连接。其他设备需手动连接。" key:@"launch" tag:MWLaunch],
            MWFormRow(@"连接时自动解锁", reason, unlock),
            [self toggle:@"主动断开时锁定远程 Mac"
                    help:[_model[@"lockAvailable"] isEqual:@NO] ? @"当前 Host 不支持此操作。" : @"只在点击断开连接时请求锁定。掉线和退出应用不会触发。"
                     key:@"lockOnExit" tag:MWLockOnExit]
        ])
    ];
}
- (NSArray *)displayPage {
    NSButton *reset = MWFormButton(@"恢复默认", _target, @selector(changeSetting:));
    reset.tag = MWResetVideo;
    reset.enabled = ![_model[@"profile"] isEqual:MWDefaultVideoProfile()];
    NSString *help = [self flag:@"connected"] && ![self flag:@"videoSettings"] ?
        @"已保存在本机。更新远端 Host 后可使用这些参数。" :
        @"只调整实时视频，不改变远端屏幕。静止时帧率可能降低。";
    return @[
        MWGroup(@"桌面与独立窗口", @[
            [self choice:@"传输分辨率上限" tag:MWResolution values:@[@0,@3840,@2560,@1920]
                    labels:@[@"原始尺寸（最高 5K）",@"4K · 3840 × 2160",@"2560 × 1440",@"1920 × 1080"] key:@"edge"],
            [self choice:@"目标帧率" tag:MWRate values:@[@60,@30] labels:@[@"60 fps",@"30 fps"] key:@"fps"],
            [self choice:@"画质" tag:MWQuality values:@[@"balanced",@"detail",@"economy"]
                    labels:@[@"均衡",@"优先清晰度",@"节省带宽"] key:@"quality"]
        ]),
        MWGroup(nil, @[
            MWFormRow(@"HEVC 硬件编码", help, reset),
            MWFormRow(@"系统锁屏", @"使用固定的视频参数。", valueLabel(@"2560 × 1440 · 30 fps"))
        ])
    ];
}
- (NSArray *)windowsPage {
    BOOL sync = [self flag:@"sync"];
    NSSwitch *mirrors = MWFormSwitch(sync, _target, @selector(toggleWindowSync:));
    mirrors.enabled = ![self flag:@"waiting"];
    NSSwitch *dock = MWFormSwitch(sync && [self flag:@"dock"], _target, @selector(toggleDock:));
    dock.enabled = sync;
    return @[
        MWGroup(@"独立窗口", @[
            MWFormRow(@"同步远程窗口", @"关闭后只保留远程桌面，远端应用继续运行。", mirrors),
            MWFormRow(@"在程序坞中显示远程应用", sync ? @"也可通过 ⌘Tab 切换远程应用。" : @"开启窗口同步后可用。", dock)
        ]),
        MWGroup(@"远程桌面", @[
            [self toggle:@"连接后打开桌面" help:@"关闭后，双击主窗口中的设备或按 ⇧⌘D 打开。" key:@"openDesktop" tag:MWDesktopOnConnect],
            [self toggle:@"打开桌面时自动全屏" help:@"下次打开桌面窗口时生效。" key:@"fullscreen" tag:MWDesktopFull],
            MWFormRow(@"返回远程桌面", nil, valueLabel(@"⇧⌘D"))
        ])
    ];
}
- (NSArray *)inputPage {
    return @[
        MWGroup(@"键盘", @[
            [self toggle:@"同步中英文输入法" help:@"两台 Mac 都需启用 ABC 和简体拼音。" key:@"language" tag:MWInputSource],
            [self toggle:@"将 ⌘ 组合键发送到远程 Mac" help:@"设置和系统保留的快捷键仍在本机处理。独立窗口中的 ⌘H 和 ⌘Q 也留在本机。"
                     key:@"commands" tag:MWCommandKeys]
        ]),
        MWGroup(@"鼠标与触控板", @[
            [self toggle:@"反转远程滚动方向" help:@"仅影响发送到远程 Mac 的滚动操作。" key:@"reverse" tag:MWScroll]
        ]),
        MWGroup(@"本机快捷键", @[
            MWFormRow(@"打开设置", nil, valueLabel(@"⌘,")),
            MWFormRow(@"切换全屏", nil, valueLabel(@"⌃⌘F"))
        ])
    ];
}
- (NSView *)transfer:(NSString *)name kind:(NSUInteger)kind help:(NSString *)help {
    NSSwitch *toggle = MWFormSwitch([_model[@"enabled"] unsignedIntegerValue] & kind, _target, @selector(changeSetting:));
    toggle.tag = kind == MWTransferText ? MWClipboard : MWFile;
    toggle.enabled = ([_model[@"available"] unsignedIntegerValue] & kind) != 0;
    if (![self flag:@"connected"])
        help = @"连接后可检查远端授权。";
    else if ([self flag:@"busy"])
        help = @"请等待当前传送结束。";
    else if (!toggle.enabled)
        help = @"需在远端 Host 中允许并重新连接。";
    return MWFormRow(name, help, toggle);
}
- (NSTextField *)permission:(NSString *)key {
    return valueLabel(![self flag:@"verified"] ? @"未连接" : !_model[key] ? @"未知" :
                      [self flag:key] ? @"已允许" : @"未允许");
}
- (NSArray *)sharingPage {
    return @[
        MWGroup(@"本次连接", @[
            [self transfer:@"手动传送剪贴板" kind:MWTransferText help:@"仅限 16 KiB 以内的纯文本，断开后关闭。"],
            [self transfer:@"手动传送文件" kind:MWTransferFiles help:@"每次选择一个文件，最大 1 MiB，断开后关闭。"]
        ]),
        MWGroup(@"远端授权", @[
            MWFormRow(@"屏幕录制与辅助功能", nil, [self permission:@"verified"]),
            MWFormRow(@"主屏桌面与程序坞", nil, [self permission:@"desktop"]),
            MWFormRow(@"锁屏交互", nil, [self permission:@"login"]),
            MWFormRow(@"应用声音", @"需在独立窗口的 MacWeave 菜单中选择收听。", [self permission:@"audio"])
        ]),
        MWCaption(@"请在远程 Mac 上打开 MacWeave Host 修改共享授权。修改后重新连接。", YES, MWGroupWidth)
    ];
}
- (void)rebuild {
    NSArray *groups = _page == 0 ? self.generalPage : _page == 1 ? self.displayPage : _page == 2 ? self.windowsPage :
                      _page == 3 ? self.inputPage : self.sharingPage;
    NSView *form = MWForm(groups);
    NSRect old = self.frame;
    NSRect next = [self frameRectForContentRect:NSMakeRect(old.origin.x, 0, MWFormWidth, NSHeight(form.frame))];
    next.origin.y = NSMaxY(old) - NSHeight(next);
    [self setFrame:[self constrainFrameRect:next toScreen:self.screen] display:YES];
    self.contentView = form;
    [self recalculateKeyViewLoop];
}
@end
