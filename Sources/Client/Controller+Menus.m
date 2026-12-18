// The menu bar, the settings window and the actions they send to the selected controller.
#import "Controller.h"
#import "Library.h"
#import "SettingsWindow.h"
#import "Preferences.h"
#import "Transfer.h"


@implementation Controller (Menus)
- (NSMenuItem *)add:(NSMenu *)menu name:(NSString *)name action:(SEL)action key:(NSString *)key {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name action:action keyEquivalent:key];
    item.target = self;
    [menu addItem:item];
    return item;
}
- (NSMenu *)sub:(NSMenu *)menu name:(NSString *)name {
    NSMenu *m = [[NSMenu alloc] initWithTitle:name];
    m.autoenablesItems = NO;
    m.allowsContextMenuPlugIns = NO;
    [self add:menu name:name action:NULL key:@""].submenu = m;
    return m;
}
- (void)populate:(NSMenu *)m rows:(NSArray *)rows w:(Twin *)w path:(NSArray *)path names:(NSArray *)names {
    for (NSDictionary *d in rows) {
        if ([d[@"sep"] boolValue]) {
            [m addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSString *title = d[@"title"];
        if (!title.length)
            continue;
        NSArray *idx = [path arrayByAddingObject:d[@"n"]], *labels = [names arrayByAddingObject:title];
        NSMenuItem *item = [self add:m name:title action:NULL key:@""];
        item.enabled = [d[@"enabled"] boolValue];
        item.state = [d[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        if (d[@"items"]) {
            NSMenu *child = [[NSMenu alloc] initWithTitle:title];
            child.autoenablesItems = NO;
            child.allowsContextMenuPlugIns = NO;
            item.submenu = child;
            [self populate:child rows:d[@"items"] w:w path:idx names:labels];
        } else if (path.count) {
            item.action = @selector(relay:);
            item.representedObject =
                @{@"path" : idx, @"labels" : labels, @"id" : w.row[@"id"], @"pid" : w.row[@"pid"]};
        }
    }
}
- (void)refreshPreferences {
    if (!preferences || !self.isSelected)
        return;
    NSMutableDictionary *model = [@{
        @"peer":self.peer, @"lockOnExit":@([self preference:MWLockWhenClosing]),
        @"lockAvailable":@(!connected || supportsLock), @"canEdit":@(!nextTry),
        @"primary":@(device && device == library.store.defaultDevice),
        @"state":state ?: @"未连接", @"connected":@(connected), @"waiting":@(waiting),
        @"verified":@(connected || remoteLocked), @"canEnroll":@(unlockAccountMatches && linkSession.unlockBinding.length == 44),
        @"enrolled":@(autoUnlock.enrolled), @"unlock":@(autoUnlock.enabled),
        @"sync":@(syncWindows), @"dock":@(![self preference:MWHideRemoteApps]), @"fullscreen":@(![self preference:MWDesktopWindowed]),
        @"launch":@([[device.defaults objectForKey:MWManualLaunch] isEqual:@NO]), @"commands":@(![self preference:MWKeepShortcuts]),
        @"language":@(![self preference:MWKeepLanguage]), @"reverse":@([self preference:MWReverseScroll]),
        @"openDesktop":@(![self preference:MWManualDesktop]), @"profile":self.profile, @"videoSettings":@(hostSupportsVideo),
        @"available":@((transfers.token ? 0 : transfers.available)), @"enabled":@(transfers.enabled), @"busy":@(transfers.token != nil)
    } mutableCopy];
    if (hostPermissions)
        [model addEntriesFromDictionary:hostPermissions];
    preferences.title = [@"MacWeave 设置 · " stringByAppendingString:self.displayName];
    [preferences refresh:model];
}
- (void)menus {
    if (!self.isSelected || menuDepth > 0)
        return;
    dirty = NO;
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"MacWeave"];
    bar.autoenablesItems = NO;
    NSMenu *app = [self sub:bar name:@"MacWeave"];
    [self add:app name:@"设置…" action:@selector(showSettings:) key:@","];
    [self add:app name:@"主窗口" action:@selector(status:) key:@""];
    if (status.keyWindow || preferences.keyWindow)
        [self add:app name:@"关闭窗口" action:@selector(closeLocal:) key:@"w"];
    [self add:app name:@"连接设置…" action:@selector(settings:) key:@""].enabled = !connected && !waiting && !nextTry;
    NSString *label = autoUnlock.enrolled && !autoUnlock.enabled ? @"连接时自动解锁（已暂停）…" : @"连接时自动解锁…";
    NSMenuItem *unlockItem = [self add:app name:label action:@selector(editUnlock:) key:@""];
    unlockItem.enabled = endpoint != nil;
    unlockItem.state =
        autoUnlock.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *sync = [self add:app name:@"同步远程窗口" action:@selector(toggleWindowSync:) key:@""];
    sync.state = syncWindows ? NSControlStateValueOn : NSControlStateValueOff;
    sync.enabled = endpoint && !waiting;
    NSMenuItem *icons = [self add:app name:@"在程序坞中显示远程应用" action:@selector(toggleDock:) key:@""];
    icons.enabled = endpoint && syncWindows;
    icons.state = syncWindows && ![self preference:MWHideRemoteApps] ? NSControlStateValueOn : NSControlStateValueOff;
    [self add:app name:@"连接远程 Mac" action:@selector(connect:) key:@""].enabled = endpoint && !connected && !waiting && !nextTry;
    [self add:app name:@"断开连接" action:@selector(stop:) key:@""].enabled = connected || waiting || nextTry > 0;
    [app addItem:NSMenuItem.separatorItem];
    Twin *w = keyTwin();
    if (w.session != self)
        w = nil;
    // The desktop sends plain ⌘Q and ⌘H to the remote app in front.
    BOOL remoteApp = w.desktop && ![self preference:MWKeepShortcuts];
    [self add:app name:@"隐藏 MacWeave" action:@selector(hideApp:) key:remoteApp ? @"" : @"h"];
    [self add:app name:@"退出 MacWeave" action:@selector(quit:) key:remoteApp ? @"" : @"q"];
    if (connected && syncWindows && canListen) {
        NSMenuItem *audio = [self add:app name:audioToken ? @"停止收听" : @"收听当前应用的声音…" action:@selector(listen:) key:@""];
        audio.enabled = audioToken || ([self authorized:w] && !w.desktop && !MWTransient(w.row));
    }
    if (w && [front isEqual:w.row[@"id"]] && remoteMenus.count)
        [self populate:bar rows:remoteMenus w:w path:@[] names:@[]];
    [library fillDevices:[self sub:bar name:@"设备"]];
    NSMenu *list = [self sub:bar name:@"远程窗口"];
    if ([desktopView desktopTitle]) {
        NSMenuItem *item = [self add:list name:[desktopView desktopTitle] action:@selector(desktop:) key:@"d"];
        item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
        item.state = w.desktop ? NSControlStateValueOn : NSControlStateValueOff;
        if (w.desktop)
            [self add:list name:@"关闭桌面窗口" action:@selector(closeDesktop:) key:remoteApp ? @"" : @"w"];
    }
    BOOL fullScreen = w.desktop ? !!(w.styleMask & NSWindowStyleMaskFullScreen) : [w.row[@"full"] boolValue];
    NSMenuItem *full = [self add:list name:fullScreen ? @"退出全屏" : @"进入全屏" action:@selector(full:) key:@"f"];
    full.keyEquivalentModifierMask = NSEventModifierFlagControl | NSEventModifierFlagCommand;
    full.enabled = w && !MWTransient(w.row) && (w.desktop || [front isEqual:w.row[@"id"]]);
    [list addItem:NSMenuItem.separatorItem];
    NSArray *ordered = [twins.allValues sortedArrayUsingComparator:^NSComparisonResult(Twin *a, Twin *b) {
        return [a.title localizedStandardCompare:b.title];
    }];
    for (Twin *t in ordered) {
        NSString *label = t.title;
        if ([t.row[@"mini"] boolValue] || [t.row[@"hidden"] boolValue])
            label = [@"◇  " stringByAppendingString:label];
        NSMenuItem *item = [self add:list name:label action:@selector(pick:) key:@""];
        item.representedObject = t.row[@"id"];
        item.state = t == w ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (connected)
        [transfers menu:[self sub:bar name:@"传送"]];
    NSApp.mainMenu = bar;
    if (preferences.visible)
        [self refreshPreferences];
}
- (void)desktop:(id)sender {
    [desktopView showDesktop];
}
- (void)closeDesktop:(id)sender {
    [[desktopView desktopWindow] performClose:nil];
}
- (void)closeLocal:(id)sender {
    NSWindow *key = NSApp.keyWindow;
    if (key && (key == status || key == preferences))
        [key performClose:nil];
}
- (void)windowDidBecomeKey:(NSNotification *)event {
    if (event.object == loginWindow)
        [self activateSession];
    updateMenus();
}
- (void)windowDidResignKey:(NSNotification *)event { updateMenus(); }
- (void)status:(id)sender {
    if (!self.isSelected || shuttingDown || isLocked())
        return;
    returnToDesktop = NO;
    [preferences orderOut:nil];
    [self showStatus];
}
- (void)showSettings:(id)sender {
    if (!self.isSelected || shuttingDown || isLocked())
        return;
    [self releaseKeys];
    if (!device && library) {
        [self settings:sender];
        return;
    }
    if (!preferences) {
        preferences = [[MWSettingsWindow alloc] initWithTarget:self];
        preferences.delegate = self;
    }
    [self refreshPreferences];
    if (!preferences.visible)
        [preferences center];
    [preferences makeKeyAndOrderFront:nil];
}
- (void)changeSetting:(NSControl *)control {
    if (!self.isSelected || !preferences.keyWindow || shuttingDown || isLocked())
        return;
    if (control.tag >= MWResolution && control.tag <= MWResetVideo) {
        NSMutableDictionary *profile = [self.profile mutableCopy];
        if (control.tag == MWResetVideo)
            profile = [MWDefaultVideoProfile() mutableCopy];
        else {
            NSString *key = @[@"edge", @"fps", @"quality"][control.tag - MWResolution];
            profile[key] = [(NSPopUpButton *)control selectedItem].representedObject;
        }
        if (!MWValidVideoProfile(profile))
            return;
        [device.defaults setObject:profile forKey:MWVideoPreference];
        if (connected && hostSupportsVideo)
            [linkSession post:@{@"op":@"videoProfile", @"profile":profile}];
    } else if (control.tag == MWClipboard || control.tag == MWFile) {
        [transfers toggleKind:control.tag == MWClipboard ? MWTransferText : MWTransferFiles];
    } else {
        BOOL on = [(NSSwitch *)control state] == NSControlStateValueOn;
        switch (control.tag) {
            case MWLockOnExit: [device.defaults setBool:on forKey:MWLockWhenClosing]; break;
            case MWLaunch:
                if (device == library.store.defaultDevice)
                    [device.defaults setBool:!on forKey:MWManualLaunch];
                break;
            case MWDesktopOnConnect: [device.defaults setBool:!on forKey:MWManualDesktop]; break;
            case MWDesktopFull: [device.defaults setBool:!on forKey:MWDesktopWindowed]; break;
            case MWInputSource: [device.defaults setBool:!on forKey:MWKeepLanguage]; applied = nil; break;
            case MWCommandKeys: [device.defaults setBool:!on forKey:MWKeepShortcuts]; break;
            case MWScroll: [device.defaults setBool:on forKey:MWReverseScroll]; break;
        }
    }
    [self refreshPreferences];
}
- (void)hideApp:(id)sender {
    [NSApp hide:nil];
}
- (void)settings:(id)sender {
    if (!self.isSelected || connected || waiting || nextTry > 0 || isLocked())
        return;
    [self status:nil];
    [library act:device ? @"edit" : @"add" identifier:device.identifier];
}
- (void)windowWillClose:(NSNotification *)notification {
    if (preferences && notification.object == preferences) {
        BOOL reveal = returnToDesktop && connected && !syncWindows;
        returnToDesktop = NO;
        if (reveal && !shuttingDown && !isLocked()) {
            if ([desktopView desktopTitle] && ([desktopView desktopWindow] || ![self preference:MWManualDesktop]))
                [desktopView showDesktop];
            else
                [self showStatus];
        }
        return;
    }
    // Keep the dismissed viewer until disconnect. Activating the app alone
    // must not re-open a login window the user deliberately closed.
    if (!self.isSelected || notification.object != loginWindow || !remoteLocked || shuttingDown || isLocked())
        return;
    [self displayStatus];
    if (NSApp.active)
        [status makeKeyAndOrderFront:nil];
    else
        [status orderFront:nil];
}
- (void)connect:(id)sender {
    if (!self.isSelected || isLocked() || shuttingDown)
        return;
    if (!endpoint) {
        [self settings:sender];
        return;
    }
    [self updateVisibility];
    if (remoteLocked) {
        [self presentLogin];
        return;
    }
    if (!connected) {
        tries = 0;
        [self start:YES];
        return;
    }
    if ([desktopView desktopTitle])
        [desktopView showDesktop];
    else if (syncWindows)
        [self raiseLocally:[self availableMirror]];
}
- (void)stop:(id)sender {
    if ((!connected && !waiting && nextTry <= 0) || lockDeadline || !self.isSelected)
        return;
    if (connected && supportsLock && [self preference:MWLockWhenClosing]) {
        [self releaseKeys];
        [transfers stop];
        lockDeadline = now() + 3;
        [linkSession post:@{@"op":@"lockAndDisconnect"}];
        return;
    }
    BOOL unsupported = connected && !supportsLock && [self preference:MWLockWhenClosing];
    [self disconnect];
    state = unsupported ? @"已断开，当前 Host 不支持锁定" : @"已断开";
    [self showStatus];
}
- (void)quit:(id)sender {
    [NSApp terminate:nil];
}
- (void)pick:(NSMenuItem *)item {
    [self pickWindow:twins[item.representedObject]];
}
- (void)listen:(id)sender {
    if (audioToken) {
        [self stopAudio];
        return;
    }
    Twin *w = keyTwin();
    if (w.session != self)
        w = nil;
    if (!canListen || ![self authorized:w] || w.desktop || MWTransient(w.row))
        return;
    NSAlert *ask = [NSAlert new];
    ask.messageText = @"收听当前远程应用的声音？";
    ask.informativeText = @"会播放此应用所有窗口的声音。切换焦点或断开连接时停止，不使用麦克风。";
    [ask addButtonWithTitle:@"取消"];
    [ask addButtonWithTitle:@"收听"];
    if (ask.runModal != NSAlertSecondButtonReturn || !canListen || ![self authorized:w] || twins[front] != w)
        return;
    MWAudioPlayer *player = [MWAudioPlayer new];
    if (![player start]) {
        note = @"没有可用的音频输出。";
        [self showStatus];
        return;
    }
    audioPlayer = player;
    audioWindow = w;
    audioToken = NSUUID.UUID.UUIDString;
    [self transmit:w op:@"appAudio" data:@{@"token" : audioToken}];
    updateMenus();
}
- (void)toggleWindowSync:(id)sender {
    if (!self.isSelected || waiting || remoteLocked || shuttingDown)
        return;
    syncWindows = !syncWindows;
    [self.defaults setBool:!syncWindows forKey:MWDisableWindowSync];
    if (connected) {
        if (!syncWindows)
            [self discardMirrors];
        if (hostSupportsSync)
            [linkSession post:@{@"op":@"syncWindows", @"enabled":@(syncWindows)}];
        if (!syncWindows) {
            if (preferences.keyWindow) {
                returnToDesktop = YES;
            } else if ([desktopView desktopTitle] && ([desktopView desktopWindow] || ![self preference:MWManualDesktop])) {
                [desktopView showDesktop];
            } else {
                [self showStatus];
            }
        } else {
            returnToDesktop = NO;
            if (![desktopView desktopWindow])
                started = NO;
        }
    }
    updateMenus();
    [self displayStatus];
}
- (void)toggleDock:(id)sender {
    if (!self.isSelected || !syncWindows)
        return;
    [device.defaults setBool:![self preference:MWHideRemoteApps] forKey:MWHideRemoteApps];
    [self updateDock];
    updateMenus();
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self updateVisibility];
    if (self.isSelected && remoteLocked && !loginWindow && !(canPreviewLogin && status.visible))
        [self presentLogin];
    [self completeDockSelection];
}
- (void)full:(id)sender {
    Twin *w = keyTwin();
    if (w.session == self && self.isSelected)
        [w toggleFullScreen:nil];
}
- (void)relay:(NSMenuItem *)sender {
    Twin *w = keyTwin();
    if (w.session != self)
        w = nil;
    NSDictionary *m = sender.representedObject;
    if (sender.enabled && [w.row[@"id"] isEqual:m[@"id"]] && [w.row[@"pid"] isEqual:m[@"pid"]])
        [self command:w op:@"menu" data:m];
}
@end
