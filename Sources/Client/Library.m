// Application delegate: device list, navigation and the menus shared by all controllers.
#import "Library.h"
#import "Controller.h"
#import "DeviceEditor.h"
#import "Discovery.h"

Controller *controller;
MWLibrary *library;
MWConnectionPanel *status;
MWSettingsWindow *preferences;
BOOL dirty, shuttingDown;
int menuDepth;

void updateMenus(void) { dirty = YES; }

// AppKit can reopen the viewer without a click, for instance at sign-in.
// Never use the focus we request ourselves as evidence of a user launch.
static BOOL desktopLaunch(NSAppleEventDescriptor *event, AEEventID kind) {
    if (event.eventClass != kCoreEventClass || event.eventID != kind ||
        [event paramDescriptorForKeyword:keyAELaunchedAsLogInItem] ||
        [event paramDescriptorForKeyword:keyAELaunchedAsServiceItem])
        return NO;
    pid_t sender = [event attributeDescriptorForKeyword:keySenderPIDAttr].int32Value;
    if (sender <= 1)
        return NO;
    NSString *path = [NSRunningApplication runningApplicationWithProcessIdentifier:sender].executableURL.path;
    return [path isEqual:@"/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"] ||
           [path isEqual:@"/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"];
}

@implementation MWLibrary
- (Controller *)session:(MWDevice *)entry {
    Controller *result = entry ? self.sessions[entry.identifier] : nil;
    if (!result) {
        result = [Controller new];
        [result setup:entry];
        if (entry)
            self.sessions[entry.identifier] = result;
    }
    return result;
}
- (void)showRows {
    NSMutableArray *rows = [NSMutableArray array];
    for (MWDevice *d in self.store.devices) {
        Controller *c = [self session:d];
        NSString *network = MWNetworkLabel(d.endpoint.source);
        if (c->connectedAt) {
            NSUInteger seconds = (NSUInteger)(now() - c->connectedAt);
            network = [network stringByAppendingFormat:@" · %02lu:%02lu:%02lu", seconds / 3600,
                       seconds / 60 % 60, seconds % 60];
        }
        [rows addObject:@{@"id":d.identifier, @"name":d.name, @"user":d.endpoint.user,
            @"favorite":@(d.favorite), @"default":@(d == self.store.defaultDevice),
            @"status":c.summary, @"network":network, @"address":d.endpoint.address,
            @"online":@(c->connected), @"busy":@(c->waiting || c->nextTry > 0)}];
    }
    [status renderDevices:rows selected:controller->device.identifier];
}
- (void)alert:(NSString *)reason {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"无法修改设备";
    alert.informativeText = reason ?: @"请检查设备列表的写入权限，或重新打开 MacWeave。";
    [alert runModal];
}
- (void)act:(NSString *)action identifier:(NSString *)identifier {
    if (isLocked() || shuttingDown || NSApp.modalWindow)
        return;
    MWDevice *entry = [self.store device:identifier];
    BOOL add = [action isEqual:@"add"];
    if (!add && !entry)
        return;
    Controller *c = entry ? [self session:entry] : nil;
    if ([action isEqual:@"select"] || [action isEqual:@"open"]) {
        [c activateSession];
        if ([action isEqual:@"open"]) {
            if (c.homeMode == MWNoDesktop)
                [c toggleWindowSync:nil];
            else
                [c connect:nil];
        }
        return;
    }
    if (self.store.readOnly) {
        [self alert:@"设备列表为只读，已保留原文件。"];
        return;
    }
    BOOL ok = NO;
    if ([action isEqual:@"favorite"])
        ok = [self.store toggleFavorite:entry];
    else if ([action isEqual:@"default"])
        ok = [self.store makeDefault:entry];
    else if ([action isEqual:@"up"] || [action isEqual:@"down"])
        ok = [self.store move:entry by:[action isEqual:@"up"] ? -1 : 1];
    else {
        if (c && (c->connected || c->waiting || c->nextTry))
            return;
        if (add || [action isEqual:@"edit"]) {
            NSDictionary *values = MWEditDevice(status, entry.name, entry.endpoint);
            if (!values || isLocked() || (c && (c->connected || c->waiting || c->nextTry)))
                return;
            NSError *error = nil;
            entry = [self.store save:entry name:values[@"name"] endpoint:values[@"endpoint"] error:&error];
            if (!entry) {
                [self alert:error.localizedDescription];
                return;
            }
            if (c)
                [self.sessions removeObjectForKey:identifier];
            [[self session:entry] activateSession];
            ok = YES;
        } else if ([action isEqual:@"remove"]) {
            if (c->autoUnlock.enrolled) {
                [self alert:@"请先在这台设备的设置里关闭自动解锁并移除钥匙串登记。"];
                return;
            }
            NSAlert *ask = [NSAlert new];
            ask.messageText = [NSString stringWithFormat:@"移除「%@」？", c.displayName];
            ask.informativeText = @"仅移除这台设备的连接和偏好。SSH 配对与远端文件会保留。";
            [ask addButtonWithTitle:@"取消"];
            [ask addButtonWithTitle:@"移除"];
            if (ask.runModal != NSAlertSecondButtonReturn || isLocked() || c->connected || c->waiting || c->nextTry)
                return;
            ok = [self.store remove:entry];
            if (ok) {
                [self.sessions removeObjectForKey:identifier];
                if (c.isSelected)
                    [[self session:self.store.defaultDevice] activateSession];
            }
        }
    }
    if (!ok)
        [self alert:nil];
    updateMenus();
    [controller displayStatus];
}
- (void)selectMenu:(NSMenuItem *)sender {
    [NSApp activateIgnoringOtherApps:YES];
    [self act:@"open" identifier:sender.representedObject];
}
- (void)fillDevices:(NSMenu *)menu {
    menu.autoenablesItems = NO;
    for (MWDevice *entry in self.store.devices) {
        Controller *c = [self session:entry];
        NSString *title = [NSString stringWithFormat:@"%@%@ · %@", entry.favorite ? @"★ " : @"", c.displayName, c.summary];
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(selectMenu:) keyEquivalent:@""];
        item.representedObject = entry.identifier;
        item.target = self;
        item.toolTip = c.peer;
        item.state = c.isSelected ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (menu.numberOfItems)
        [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"管理设备…" action:@selector(home:) keyEquivalent:@""].target = self;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    [self fillDevices:menu];
    [menu addItemWithTitle:@"设置…" action:@selector(showSettings:) keyEquivalent:@""].target = self;
    if (controller->connected || controller->waiting || controller->nextTry) {
        NSString *title = [@"断开 " stringByAppendingString:controller.displayName];
        [menu addItemWithTitle:title action:@selector(stop:) keyEquivalent:@""].target = controller;
    }
}
- (NSMenu *)applicationDockMenu:(NSApplication *)app {
    NSMenu *menu = [NSMenu new];
    [self fillDevices:menu];
    return menu;
}
- (void)home:(id)sender { [controller status:sender]; }
- (void)connect:(id)sender { [controller connect:sender]; }
- (void)stop:(id)sender { [controller stop:sender]; }
- (void)toggleWindowSync:(id)sender { [controller toggleWindowSync:sender]; }
- (void)showSettings:(id)sender { [controller showSettings:sender]; }
- (void)viewLogin:(id)sender { [controller viewLogin:sender]; }
- (void)windowWillClose:(NSNotification *)n {
    if (n.object == status) {
        [controller endLoginPreview];
        [status renderPreview:nil locked:NO];
    }
}
- (void)windowDidBecomeKey:(NSNotification *)n { updateMenus(); }
- (void)windowDidResignKey:(NSNotification *)n {
    if (n.object == status)
        [controller endLoginPreview];
    updateMenus();
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    signal(SIGPIPE, SIG_IGN);
    self.store = [MWDeviceStore new];
    self.sessions = [NSMutableDictionary dictionary];
    controller = [self session:self.store.defaultDevice];
    status = [[MWConnectionPanel alloc] initWithTarget:self];
    status.delegate = self;
    status.deviceAction = ^(NSString *action, NSString *identifier) {
        [library act:action identifier:identifier];
    };
    self.indicator = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.indicator.button.image = [NSImage imageWithSystemSymbolName:@"macwindow.on.rectangle"
                                             accessibilityDescription:@"MacWeave"];
    self.indicator.button.toolTip = @"MacWeave";
    self.indicator.menu = [NSMenu new];
    self.indicator.menu.delegate = self;
    [controller menus];
    installKeys();
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidBeginTrackingNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *n) {
                                                    menuDepth++;
                                                }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidEndTrackingNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *n) {
                                                    menuDepth = MAX(0, menuDepth - 1);
                                                }];
    BOOL direct = [n.userInfo[NSApplicationLaunchIsDefaultLaunchKey] boolValue] &&
                  desktopLaunch(NSAppleEventManager.sharedAppleEventManager.currentAppleEvent, kAEOpenApplication);
    [controller showStatus];
    [controller launchConnection:direct];
    repeat(.1, ^{
        for (Controller *session in library.sessions.allValues)
            [session tick];
        if (dirty)
            [controller menus];
        if (status.visible && !status.miniaturized && (status.occlusionState & NSWindowOcclusionStateVisible))
            [controller displayStatus];
    });
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    return [controller applicationShouldHandleReopen:app hasVisibleWindows:visible];
}
- (void)applicationDidBecomeActive:(NSNotification *)n {
    [controller applicationDidBecomeActive:n];
}
- (void)applicationWillResignActive:(NSNotification *)n {
    [controller applicationWillResignActive:n];
}
- (void)applicationWillTerminate:(NSNotification *)n {
    shuttingDown = YES;
    for (Controller *session in self.sessions.allValues)
        [session disconnect];
}
@end
