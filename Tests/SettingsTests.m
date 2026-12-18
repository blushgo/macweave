// Run with MW_TEST_APPKIT=1 in a graphical login session. No SSH, capture,
// TCC requests, real settings, system menu bar or visible windows.
#import "SettingsWindow.h"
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
        @"sync":@NO, @"fullscreen":@YES, @"language":@YES, @"commands":@YES, @"launch":@YES,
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
            host(style);
        }
        puts("OK: native settings pages, light/dark layout, sync dependencies, Host cancel and validation.");
    }
}
