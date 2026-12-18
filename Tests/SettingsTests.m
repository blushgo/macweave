// Run with MW_TEST_APPKIT=1 in a graphical login session. No SSH, capture,
// TCC requests, real settings, system menu bar or visible windows.
#import "SettingsWindow.h"
#import "ConnectionPanel.h"
#import "VideoProfile.h"
#import "LoginSample.h"
#import "VideoSurface.h"
#import "../Sources/Host/HostSettings.m"
#include <assert.h>

NSString *MWViewerLabel;

@interface MWTestDefaults : NSObject
@property NSMutableDictionary *saved;
@end
@implementation MWTestDefaults
- (BOOL)boolForKey:(NSString *)key { return [_saved[key] boolValue]; }
- (NSString *)stringForKey:(NSString *)key { return _saved[key]; }
- (void)setObject:(id)value forKey:(NSString *)key { _saved[key] = value; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { _saved[key] = @(value); }
@end

static NSControl *findControl(NSView *root, NSString *name) {
    if ([root isKindOfClass:NSControl.class] && [root.accessibilityLabel isEqual:name])
        return (NSControl *)root;
    for (NSView *child in root.subviews) {
        NSControl *found = findControl(child, name);
        if (found)
            return found;
    }
    return nil;
}
static void checkRows(NSView *root) {
    for (NSView *child in root.subviews) {
        if ([child isKindOfClass:NSBox.class] && [(NSBox *)child boxType] == NSBoxCustom) {
            for (NSView *row in [(NSBox *)child contentView].subviews) {
                if ([row isKindOfClass:NSBox.class])
                    continue;
                NSView *right = row.subviews.lastObject;
                assert(NSWidth(right.frame) > 0 && NSHeight(right.frame) > 0);
                for (NSView *field in row.subviews) {
                    assert(NSContainsRect(row.bounds, field.frame));
                    if (field != right)
                        assert(NSMaxX(field.frame) < NSMinX(right.frame));
                }
            }
        } else if (![child isKindOfClass:NSControl.class])
            checkRows(child);
    }
}
static void verify(NSWindow *window, NSString *name, NSString *style) {
    [window.contentView layoutSubtreeIfNeeded];
    if (![window isKindOfClass:MWConnectionPanel.class]) {
        assert(NSWidth(window.contentView.frame) == MWFormWidth && NSHeight(window.frame) <= 700);
        checkRows(window.contentView);
    }
    NSString *directory = NSProcessInfo.processInfo.environment[@"MW_TEST_PREVIEWS"];
    if (directory) {
        NSView *root = window.contentView;
        NSBitmapImageRep *bitmap = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
        [window.effectiveAppearance performAsCurrentDrawingAppearance:^{
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
            [NSColor.windowBackgroundColor setFill];
            NSRectFill(root.bounds);
            [root displayRectIgnoringOpacity:root.bounds inContext:NSGraphicsContext.currentContext];
            [NSGraphicsContext restoreGraphicsState];
        }];
        NSString *file = [NSString stringWithFormat:@"%@-%@.png", name, style];
        NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        assert([png writeToFile:[directory stringByAppendingPathComponent:file] atomically:YES]);
    }
}
static void client(NSString *style) {
    MWSettingsWindow *window = [[MWSettingsWindow alloc] initWithTarget:nil];
    NSDictionary *model = @{@"peer":@"user@192.0.2.1", @"state":@"已连接远程 Mac", @"connected":@YES,
        @"verified":@YES, @"desktop":@YES, @"videoSettings":@YES, @"profile":MWDefaultVideoProfile(),
        @"sync":@NO, @"openDesktop":@YES, @"fullscreen":@YES, @"language":@YES, @"commands":@YES, @"launch":@YES,
        @"login":@YES, @"canEnroll":@YES, @"audio":@NO, @"primary":@YES, @"canEdit":@YES,
        @"lockOnExit":@NO, @"lockAvailable":@YES};
    [window refresh:model];
    assert(window.toolbar.items.count == 5);
    for (NSToolbarItem *item in window.toolbar.items) {
        assert(item.image && [NSApp sendAction:item.action to:item.target from:item]);
        assert([window.toolbar.selectedItemIdentifier isEqual:item.itemIdentifier]);
        verify(window, item.label, style);
        if ([item.label isEqual:@"通用"]) {
            NSString *lock = @"主动断开时锁定远程 Mac", *launch = @"打开 MacWeave 时连接", *edit = @"连接设置…";
            NSSwitch *control = (id)findControl(window.contentView, lock);
            assert(control.enabled && control.tag == MWLockOnExit && control.state == NSControlStateValueOff);
            assert(findControl(window.contentView, launch).enabled && !findControl(window.contentView, edit).enabled);
            NSMutableDictionary *other = model.mutableCopy;
            [other addEntriesFromDictionary:@{@"primary":@NO, @"launch":@NO, @"lockOnExit":@YES, @"lockAvailable":@NO}];
            [window refresh:other];
            verify(window, @"General-unsupported", style);
            control = (id)findControl(window.contentView, lock);
            assert(!control.enabled && control.state == NSControlStateValueOn);
            assert(!findControl(window.contentView, launch).enabled);
            [other addEntriesFromDictionary:@{@"connected":@NO, @"canEdit":@NO, @"lockAvailable":@YES}];
            [window refresh:other];
            assert(!findControl(window.contentView, edit).enabled && findControl(window.contentView, lock).enabled);
            other[@"canEdit"] = @YES;
            [window refresh:other];
            assert(findControl(window.contentView, edit).enabled);
            [window refresh:model];
        } else if ([item.label isEqual:@"显示"]) {
            for (NSString *label in @[@"传输分辨率上限", @"目标帧率", @"画质"])
                assert([findControl(window.contentView, label) isKindOfClass:NSPopUpButton.class]);
        } else if ([item.label isEqual:@"窗口"]) {
            assert(findControl(window.contentView, @"同步远程窗口").enabled);
            assert(findControl(window.contentView, @"连接后打开桌面").integerValue == 1);
            assert(findControl(window.contentView, @"打开桌面时自动全屏").integerValue == 1);
            NSControl *dock = findControl(window.contentView, @"在程序坞中显示远程应用");
            assert(dock && !dock.enabled);
            [window refresh:@{@"sync":@YES, @"dock":@YES}];
            assert(findControl(window.contentView, @"在程序坞中显示远程应用").enabled);
            [window refresh:@{@"sync":@NO, @"connected":@YES, @"language":@YES, @"commands":@YES,
                            @"desktop":@YES, @"verified":@YES, @"login":@YES, @"audio":@NO}];
        } else if ([item.label isEqual:@"共享与安全"]) {
            NSControl *transfer = findControl(window.contentView, @"手动传送文件");
            assert(transfer && !transfer.enabled);
        }
    }
    [window close];
}
@interface TestDevice : NSObject
@property int opens, stops;
@property NSInteger clickedRow;
@end
@implementation TestDevice
- (void)connect:(id)sender { _opens++; }
- (void)stop:(id)sender { _stops++; }
@end

static NSButton *actionButton(NSView *parent) {
    if ([parent isKindOfClass:NSButton.class] && [[(NSButton *)parent keyEquivalent] isEqual:@"\r"])
        return (NSButton *)parent;
    for (NSView *child in parent.subviews) {
        NSButton *found = actionButton(child);
        if (found)
            return found;
    }
    return nil;
}
static NSMenuItem *menuItem(NSMenu *menu, NSString *identifier) {
    for (NSMenuItem *item in menu.itemArray)
        if ([item.identifier isEqual:identifier])
            return item;
    return nil;
}
static NSDictionary *testRow(NSInteger i, NSString *status, BOOL online, BOOL busy) {
    NSString *name = i == 0 ? @"工作室 Mac mini" : i == 1 ? @"书房 MacBook Air" : @"实验室 Mac Studio";
    return @{@"id":@(i).stringValue, @"name":name, @"user":@"studio", @"favorite":@(i == 0),
             @"default":@(i == 0), @"status":status, @"network":@"雷雳网桥 · 192.0.2.1",
             @"address":[NSString stringWithFormat:@"192.0.2.%ld", i + 2], @"online":@(online), @"busy":@(busy)};
}
static void checkHomeSize(MWConnectionPanel *panel, NSButton *button) {
    NSView *root = panel.contentView;
    [root layoutSubtreeIfNeeded];
    assert(NSWidth(root.subviews.lastObject.frame) >= 500);
    CGFloat top = NSHeight(root.bounds);
    for (NSString *title in @[@"设备名称", @"连接地址", @"桌面预览", @"本机网络", @"共享模式", @"最近送显", @"SSH 往返"]) {
        NSControl *control = findControl(root, title);
        NSRect rect = [control convertRect:control.bounds toView:nil];
        assert(control && !control.hiddenOrHasHiddenAncestor);
        assert(NSWidth(rect) > 120 && NSHeight(rect) > 10 && NSContainsRect(root.bounds, rect));
        assert(NSMaxY(rect) <= top);
        top = NSMinY(rect);
    }
    assert(NSMaxY([button convertRect:button.bounds toView:nil]) <= top);
}
static void home(NSString *style) {
    TestDevice *target = [TestDevice new];
    MWConnectionPanel *panel = [[MWConnectionPanel alloc] initWithTarget:target];
    MWEndpoint *peer = [[MWEndpoint alloc] initWithUser:@"studio" source:@"192.0.2.1" address:@"192.0.2.2"];
    NSView *root = panel.contentView;
    NSTableView *table = (id)findControl(root, @"设备列表");
    NSImageView *preview = (id)findControl(root, @"桌面预览");
    NSMenu *menu = findControl(root, @"更多设备操作").menu;
    assert(table && preview && menu && table.doubleAction);
    __block NSString *action, *identifier;
    __block int requests = 0;
    panel.deviceAction = ^(NSString *kind, NSString *device) {
        action = kind;
        identifier = device;
        requests++;
    };
    [panel renderDevices:@[] selected:nil];
    [panel renderDevice:nil mode:MWNeedsEndpoint state:@"" sharing:@"—" video:nil latency:nil
                  hint:@"点「添加设备」查找附近的 Mac，或使用已配对的 SSH 地址。"];
    verify(panel, @"Home-empty", style);
    assert(table.numberOfRows == 0 && preview.hiddenOrHasHiddenAncestor);
    [actionButton(root) performClick:nil];
    assert([action isEqual:@"add"] && !identifier && requests == 1);
    NSDictionary *second = testRow(1, @"未连接", NO, NO), *third = testRow(2, @"正在连接", NO, YES);
    NSArray *rows = @[testRow(0, @"已连接", YES, NO), second, third];
    [panel renderDevices:rows selected:@"0"];
    assert(table.numberOfRows == 3 && table.selectedRow == 0 && requests == 1);
    NSGestureRecognizer *gesture = findControl(root, @"设备名称").superview.gestureRecognizers.firstObject;
    [panel renderDevice:peer mode:MWDesktopOpen state:@"已连接" sharing:@"仅桌面" video:nil latency:nil hint:@""];
    NSButton *open = actionButton(root);
    NSButton *secondary = (id)open.superview.subviews.firstObject;
    assert(open && [gesture isKindOfClass:NSClickGestureRecognizer.class] &&
           [(NSClickGestureRecognizer *)gesture numberOfClicksRequired] == 2);
    NSImage *frame = [NSImage imageWithSize:NSMakeSize(512, 288) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.systemTealColor setFill];
        NSRectFill(rect);
        return YES;
    }];
    [panel renderPreview:frame locked:NO];
    assert(preview.image == frame);
    [panel renderPreview:frame locked:YES];
    assert(!preview.image);
    for (NSNumber *entry in @[@(MWDisconnected), @(MWRetrying), @(MWConnecting), @(MWLocked), @(MWCanViewLogin),
                              @(MWDiscovering), @(MWNoDesktop), @(MWNoWindows), @(MWMirrorsOnly), @(MWDesktopStarting),
                              @(MWDesktopOpen), @(MWDesktopClosed)]) {
        MWHomeMode mode = entry.integerValue;
        [panel renderDevice:peer mode:mode state:@"测试"
                    sharing:@"仅桌面" video:@"HEVC  ·  5120 × 2880  ·  58.7 fps" latency:@"2.1 ms"
                       hint:@"双击设备返回桌面。关闭桌面会保留连接。"];
        BOOL blocked = mode == MWLocked || mode == MWConnecting || mode == MWDiscovering ||
                       mode == MWNoWindows || mode == MWDesktopStarting;
        assert(open.enabled == !blocked);
        if (mode == MWLocked || mode == MWCanViewLogin) {
            [panel renderPreview:frame locked:NO];
            assert(!preview.image);
        }
        if (mode == MWRetrying || mode == MWConnecting || mode == MWDesktopClosed) {
            assert(secondary.action == @selector(stop:));
            [secondary performClick:nil];
        }
        if (mode == MWCanViewLogin)
            assert(open.action == @selector(viewLogin:));
        if (mode == MWNoDesktop)
            assert(open.action == @selector(toggleWindowSync:));
        if (mode == MWDesktopOpen) {
            assert([open.title isEqual:@"返回桌面"]);
            assert([findControl(root, @"设备名称").stringValue isEqual:@"工作室 Mac mini"]);
            assert([findControl(root, @"连接地址").stringValue isEqual:@"studio@192.0.2.2"]);
            assert([findControl(root, @"本机网络").stringValue isEqual:rows[0][@"network"]]);
            verify(panel, @"Home", style);
            [panel renderPreview:frame locked:NO];
            verify(panel, @"Home-preview", style);
            checkHomeSize(panel, open);
        }
        if (blocked || mode == MWDesktopClosed)
            assert([NSApp sendAction:gesture.action to:gesture.target from:gesture]);
    }
    assert([open.title isEqual:@"打开桌面"] && target.opens == 1 && target.stops == 3);
    NSView *first = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
    NSMutableDictionary *elapsed = [rows[0] mutableCopy];
    elapsed[@"network"] = @"雷雳网桥 · 192.0.2.1 · 00:01:15";
    [panel renderDevices:@[elapsed, second, third] selected:@"0"];
    assert(first && first == [table viewAtColumn:0 row:0 makeIfNecessary:YES]);
    [menu.delegate menuNeedsUpdate:menu];
    assert(menuItem(menu, @"favorite").enabled && !menuItem(menu, @"edit").enabled &&
           !menuItem(menu, @"remove").enabled && !menuItem(menu, @"default").enabled &&
           !menuItem(menu, @"down").enabled);
    target.clickedRow = 0;
    assert([NSApp sendAction:table.doubleAction to:table.target from:target]);
    assert([action isEqual:@"open"] && [identifier isEqual:@"0"] && preview.image);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    assert([action isEqual:@"select"] && [identifier isEqual:@"1"] && !preview.image);
    // A refused selection must return the highlight to the authoritative device.
    [panel renderDevices:rows selected:@"0"];
    assert(table.selectedRow == 0 && requests == 3);
    [panel renderPreview:frame locked:NO];
    assert(preview.image);
    [panel renderDevices:rows selected:@"1"];
    assert(!preview.image);
    [panel renderDevice:[[MWEndpoint alloc] initWithUser:@"studio" source:@"192.0.2.1" address:@"192.0.2.3"]
                   mode:MWDisconnected state:@"未连接" sharing:@"仅桌面" video:nil latency:nil hint:@"连接远程 Mac。"];
    [secondary performClick:nil];
    assert([action isEqual:@"edit"] && [identifier isEqual:@"1"]);
    [menu.delegate menuNeedsUpdate:menu];
    assert(!menuItem(menu, @"up").enabled && menuItem(menu, @"down").enabled);
    for (NSString *kind in @[@"edit", @"favorite", @"default", @"down", @"remove"]) {
        NSMenuItem *item = menuItem(menu, kind);
        assert(item.enabled && [NSApp sendAction:item.action to:item.target from:item]);
        assert([action isEqual:kind] && [identifier isEqual:@"1"]);
    }
    [panel renderDevices:rows selected:@"2"];
    [menu.delegate menuNeedsUpdate:menu];
    assert(menuItem(menu, @"up").enabled && !menuItem(menu, @"remove").enabled && !menuItem(menu, @"edit").enabled);
    [panel renderDevices:@[rows[0], third, second] selected:@"2"];
    assert(table.selectedRow == 1);
    int before = requests;
    NSMutableArray *many = [rows mutableCopy];
    for (int i = 3; i < 30; i++)
        [many addObject:testRow(i, @"未连接", NO, NO)];
    [panel renderDevices:many selected:@"0"];
    [table scrollRowToVisible:29];
    CGFloat offset = NSMinY(table.visibleRect);
    assert(offset > 0);
    [panel renderDevices:many.copy selected:@"0"];
    many[2] = testRow(2, @"已连接", YES, NO);
    [panel renderDevices:many selected:@"0"];
    assert(NSMinY(table.visibleRect) == offset && table.selectedRow == 0 && requests == before);
    [panel renderDevices:rows selected:@"0"];
    [panel renderPreview:frame locked:NO];
    assert(!preview.image);
    [panel renderDevice:peer mode:MWDesktopClosed state:@"已连接" sharing:@"仅桌面" video:nil latency:@"2.1 ms"
                   hint:@"连接仍在。双击设备或按 ⇧⌘D 打开桌面。"];
    [panel setContentSize:NSMakeSize(1050, 748)];
    [(NSSplitView *)root setPosition:370 ofDividerAtIndex:0];
    checkHomeSize(panel, open);
    [panel setContentSize:panel.contentMinSize];
    checkHomeSize(panel, open);
    verify(panel, @"Home-small", style);
    [panel renderPreview:frame locked:NO];
    assert(preview.image);
    [panel renderDevices:@[testRow(0, @"已锁屏", NO, YES), second, third] selected:@"0"];
    [panel renderDevice:peer mode:MWCanViewLogin state:@"已锁屏" sharing:@"锁屏预览 · 只读" video:nil latency:nil
                   hint:@"双击预览或点「查看锁屏」打开登录窗口。解锁后自动恢复桌面。"];
    assert(!preview.image);
    verify(panel, @"Home-locked", style);
    CMSampleBufferRef sample = createTestLoginSample(1280, 720);
    NSWindowSharingType sharing = panel.sharingType;
    assert([panel presentLoginPreview:sample]);
    [panel renderPreview:frame locked:YES];
    AVSampleBufferDisplayLayer *player = (id)preview.layer.sublayers.lastObject;
    assert([player isKindOfClass:AVSampleBufferDisplayLayer.class] && !preview.image);
    assert([player.videoGravity isEqual:AVLayerVideoGravityResizeAspect] && panel.sharingType == NSWindowSharingNone);
    [panel setContentSize:NSMakeSize(1050, 748)];
    [panel.contentView layoutSubtreeIfNeeded];
    assert([panel presentLoginPreview:sample] && CGRectEqualToRect(player.frame, preview.bounds));
    [panel renderDevice:peer mode:MWLocked state:@"已锁屏" sharing:@"已暂停共享" video:nil latency:nil hint:@""];
    assert(!player.superlayer && !preview.image && ![panel presentLoginPreview:sample] && panel.sharingType == sharing);
    [panel renderDevice:peer mode:MWCanViewLogin state:@"已锁屏" sharing:@"已暂停共享" video:nil latency:nil hint:@""];
    assert([panel presentLoginPreview:sample]);
    player = (id)preview.layer.sublayers.lastObject;
    [panel renderDevices:@[] selected:nil];
    assert(!player.superlayer && ![panel presentLoginPreview:sample] && !preview.accessibilityHelp);
    CFRelease(sample);
    assert(!preview.image && !table.numberOfRows && requests == before);
    [panel close];
}
static void host(NSString *style) {
    MWTestDefaults *defaults = [MWTestDefaults new];
    NSDictionary *initial = @{MWShareDesktop:@YES, MWAllowLogin:@YES, MWExcludedBundleIDs:@""};
    defaults.saved = initial.mutableCopy;
    MWHostPanel *host = [MWHostPanel new];
    [host prepare:(id)defaults recording:YES control:YES];
    verify(host.window, @"Host", style);
    NSSwitch *file = (id)findControl(host.window.contentView, @"允许传送单个文件");
    assert(file && file.state == NSControlStateValueOff);
    file.state = NSControlStateValueOn;
    [host cancel:nil];
    assert([initial isEqual:defaults.saved]);
    [host prepare:(id)defaults recording:NO control:NO];
    NSControl *field = findControl(host.window.contentView, @"排除应用");
    assert(field);
    field.stringValue = @"invalid";
    [host save:nil];
    assert(host.window && [initial isEqual:defaults.saved]);
    field.stringValue = @"com.example.App, com.example.app";
    [host save:nil];
    assert([defaults.saved[MWExcludedBundleIDs] isEqual:@"com.example.app"]);
    assert([defaults.saved[MWAllowFiles] isEqual:@NO] && [defaults.saved[MWAllowText] isEqual:@NO]);
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        for (NSString *name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            NSApp.appearance = [NSAppearance appearanceNamed:name];
            NSString *style = [name isEqual:NSAppearanceNameAqua] ? @"light" : @"dark";
            client(style);
            home(style);
            host(style);
        }
        puts("OK: native settings, device list/actions, preview privacy, light/dark layout and Host validation.");
    }
}
