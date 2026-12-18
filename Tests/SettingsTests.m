// Run with MW_TEST_APPKIT=1 in a graphical login session. No SSH, capture,
// TCC requests, real settings, system menu bar or visible windows.
#import "SettingsWindow.h"
#import "ConnectionPanel.h"
#import "VideoProfile.h"
#import "../Sources/Host/HostSettings.m"
#include <assert.h>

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
    assert(NSWidth(window.contentView.frame) == MWFormWidth && NSHeight(window.frame) <= 700);
    checkRows(window.contentView);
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
    [window refresh:@{@"peer":@"user@192.0.2.1", @"state":@"已连接远程 Mac", @"connected":@YES,
        @"verified":@YES, @"desktop":@YES, @"videoSettings":@YES, @"profile":MWDefaultVideoProfile(),
        @"sync":@NO, @"openDesktop":@YES, @"fullscreen":@YES, @"language":@YES, @"commands":@YES, @"launch":@YES,
        @"login":@YES, @"canEnroll":@YES, @"audio":@NO}];
    assert(window.toolbar.items.count == 5);
    for (NSToolbarItem *item in window.toolbar.items) {
        assert(item.image && [NSApp sendAction:item.action to:item.target from:item]);
        assert([window.toolbar.selectedItemIdentifier isEqual:item.itemIdentifier]);
        verify(window, item.label, style);
        if ([item.label isEqual:@"显示"]) {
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
@property int opens;
@end
@implementation TestDevice
- (void)connect:(id)sender { _opens++; }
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
static void home(NSString *style) {
    TestDevice *target = [TestDevice new];
    MWConnectionPanel *panel = [[MWConnectionPanel alloc] initWithTarget:target];
    MWEndpoint *peer = [[MWEndpoint alloc] initWithUser:@"studio" source:@"192.0.2.1" address:@"192.0.2.2"];
    NSButton *open = actionButton(panel.contentView);
    NSGestureRecognizer *gesture = panel.contentView.subviews.firstObject.gestureRecognizers.firstObject;
    assert(open && [gesture isKindOfClass:NSClickGestureRecognizer.class] &&
           [(NSClickGestureRecognizer *)gesture numberOfClicksRequired] == 2);
    for (NSNumber *entry in @[@(MWNeedsEndpoint), @(MWDisconnected), @(MWConnecting), @(MWLocked), @(MWCanViewLogin),
                              @(MWDiscovering), @(MWNoDesktop), @(MWNoWindows), @(MWDesktopStarting),
                              @(MWDesktopOpen), @(MWDesktopClosed)]) {
        MWHomeMode mode = entry.integerValue;
        [panel renderDevice:mode == MWNeedsEndpoint ? nil : peer mode:mode state:@"测试"
                    sharing:@"仅桌面" video:@"HEVC  ·  5120 × 2880  ·  58.7 fps" latency:@"2.1 ms"
                       hint:@"双击上方设备返回桌面。关闭桌面会保留连接，断开连接不会锁定远程 Mac。"];
        BOOL blocked = mode == MWLocked || mode == MWConnecting || mode == MWDiscovering ||
                       mode == MWNoWindows || mode == MWDesktopStarting;
        assert(open.enabled == !blocked);
        if (mode == MWCanViewLogin)
            assert(open.action == @selector(viewLogin:));
        if (mode == MWNoDesktop)
            assert(open.action == @selector(toggleWindowSync:));
        if (mode == MWDesktopOpen) {
            assert([open.title isEqual:@"返回桌面"]);
            verify(panel, @"Home", style);
        }
        if (blocked || mode == MWDesktopClosed)
            assert([NSApp sendAction:gesture.action to:gesture.target from:gesture]);
    }
    assert([open.title isEqual:@"打开桌面"] && target.opens == 1);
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
        puts("OK: native settings pages, light/dark layout, sync dependencies, Host cancel and validation.");
    }
}
