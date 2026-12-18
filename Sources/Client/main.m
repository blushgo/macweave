#import "Windows.h"
#import "Candidates.h"
#import "Language.h"
#import "ConnectionPanel.h"
#import "SettingsWindow.h"
#import "Preferences.h"
#import "Transfer.h"
#import "DesktopView.h"
#import "Dock.h"
#import "TransferUI.h"
#import "AudioPlayer.h"
#import "LoginWindow.h"
#import "AutoUnlock.h"
#import "UnlockPanel.h"
#import <Carbon/Carbon.h>

static NSMutableDictionary<NSNumber *, Twin *> *twins;
static NSNumber *front, *lastFront;
static NSArray *remoteMenus;
static NSDictionary *video, *desktopFocus;
static BOOL syncWindows = YES, hostSupportsSync;
static NSString *const MWDisableWindowSync = @"DisableWindowSync";
static Link *linkSession;
static double live, lastBeat, lastFrame, nextTry, sampleTime, lastRequest;
static int delivered, tries, menuDepth, extra, latestSeq;
static BOOL waiting, connected, started, paused, dirty, shuttingDown, applying;
static BOOL remoteLocked;
static BOOL canViewLogin;
static MWLoginWindow *loginWindow;
static MWAutoUnlock *autoUnlock;
static BOOL unlockAccountMatches, foregroundConnect;
static NSString *resumeBinding;
static double resumeDeadline;
static NSString *state, *applied, *delivery, *note;
static __weak Twin *armed;
static MWConnectionPanel *status;
static MWSettingsWindow *preferences;
static NSDictionary *hostPermissions;
static BOOL hostSupportsVideo, returnToDesktop;
static MWEndpoint *endpoint;
static id controller;
static unsigned laneEpoch;
static id activity;
static MWDock *dock;
static __weak Twin *pendingDockWindow;
static double dockDeadline;
static BOOL canListen;
static NSString *audioToken;
static MWAudioPlayer *audioPlayer;
static __weak Twin *audioWindow;

void updateMenus(void) {
    dirty = YES;
}
void afterTransition(Twin *changed) {
    double mark = lastRequest;
    later(.62, ^{
        Twin *target = twins[front];
        if (!connected || !NSApp.active || !target.ready || target.changing || target.miniaturized ||
            status.keyWindow || preferences.keyWindow || desktopLive() || !changed.row || lastRequest != mark || menuDepth)
            return;
        if ([target.row[@"parent"] unsignedIntValue] && !target.parentWindow)
            return;
        if (!target.keyWindow && ![target.row[@"hidden"] boolValue]) {
            target.indirect = YES;
            [target makeKeyAndOrderFront:nil];
            target.indirect = NO;
        }
    });
}
static void stopAudio(void) {
    if (!audioToken)
        return;
    [linkSession post:@{@"op" : @"mute"}];
    [audioPlayer stop];
    audioToken = nil;
    audioPlayer = nil;
    audioWindow = nil;
    updateMenus();
}
void releaseKeys(void) {
    stopAudio();
    hideCandidates();
    if (armed)
        [linkSession post:@{@"op" : @"release"}];
    applied = nil;
    armed = nil;
}
BOOL authorized(Twin *w) {
    if (!w || !NSApp.active || !w.keyWindow || !w.ready || w.changing || w.miniaturized ||
        !connected || now() - live >= 1.7 || isLocked())
        return NO;
    if (w.desktop)
        return w == desktopWindow() && desktopReadyForInput(video);
    if (!syncWindows || ([w.row[@"parent"] unsignedIntValue] && !w.parentWindow))
        return NO;
    return !desktopLive() && [w.row[@"ax"] boolValue] && [w.row[@"id"] isEqual:front] && now() - w.seen < 1.7;
}
static void transmit(Twin *w, NSString *op, NSDictionary *data) {
    if (w.desktop) {
        desktopEvent(op, data, desktopFocus);
        return;
    }
    if (!syncWindows || !w.row)
        return;
    NSMutableDictionary *m = [@{@"op" : op, @"id" : w.row[@"id"], @"pid" : w.row[@"pid"]} mutableCopy];
    if (data)
        [m addEntriesFromDictionary:data];
    [linkSession post:m];
}
static void syncLanguage(Twin *w) {
    if (MWPreference(MWKeepLanguage) || !authorized(w) || w != armed)
        return;
    NSString *s = language();
    if (![s isEqual:@"-"] && ![applied isEqual:s]) {
        applied = s;
        transmit(w, @"lang", @{@"lang" : s});
    }
}
BOOL command(Twin *w, NSString *op, NSDictionary *data) {
    if (!authorized(w))
        return NO;
    if (![op isEqual:@"move"]) {
        armed = w;
        syncLanguage(w);
    }
    transmit(w, op, data);
    return YES;
}
void focusWindow(Twin *w, BOOL restore) {
    if (w.desktop) {
        updateDesktopMode();
        return;
    }
    if (!syncWindows || !w.row || !connected || applying || !NSApp.active || w.changing || now() - live > 2 ||
        (![w.row[@"ax"] boolValue] && ![w.row[@"otherSpace"] boolValue]))
        return;
    Twin *modal = twins[front];
    if ([modal.row[@"parent"] isEqual:w.row[@"id"]] && modal.parentWindow == w && modal.ready &&
        [modal.row[@"ax"] boolValue]) {
        [modal makeKeyAndOrderFront:nil];
        return;
    }
    if (!w.keyWindow && !restore) {
        w.indirect = YES;
        [w makeKeyAndOrderFront:nil];
        w.indirect = NO;
    }
    if (!restore && armed == w && now() - lastRequest < .2)
        return;
    if (armed != w)
        releaseKeys();
    if (restore)
        beginDesktopRestore(w);
    updateDesktopMode();
    armed = w;
    lastRequest = now();
    if (restore || ![w.row[@"id"] isEqual:front])
        transmit(w, restore ? @"restore" : @"activate", nil);
    if (authorized(w) && !applying)
        syncLanguage(w);
    updateMenus();
}
static void raiseLocally(Twin *w) {
    if (!w || !w.ready || w.miniaturized || [w.row[@"hidden"] boolValue] ||
        ([w.row[@"parent"] unsignedIntValue] && !w.parentWindow))
        return;
    w.indirect = YES;
    [w makeKeyAndOrderFront:nil];
    w.indirect = NO;
}
static void pickWindow(Twin *w) {
    if (!w)
        return;
    BOOL restore = [w.row[@"mini"] boolValue] || [w.row[@"hidden"] boolValue];
    if (!restore)
        raiseLocally(w);
    focusWindow(w, restore);
}
static void updateDock(void) {
    dock.peerName = endpoint.user.capitalizedString;
    if (syncWindows && connected && !remoteLocked && MWDockEnabled())
        [dock update:[twins.allValues valueForKey:@"row"] front:front];
    else {
        pendingDockWindow = nil;
        [dock reset];
    }
}
static void completeDockSelection(void) {
    Twin *w = pendingDockWindow;
    pendingDockWindow = nil;
    if (w && connected && !remoteLocked && NSApp.active && now() < dockDeadline && now() - w.seen < 1.7 &&
        w.row && twins[w.row[@"id"]] == w && MWDockEnabled() && !isLocked())
        pickWindow(w);
}
// Retire local mirrors only. Discard bypasses remote close/minimize actions.
static void discardMirrors(void) {
    pendingDockWindow = nil;
    [dock reset];
    applying = YES;
    if (!armed.desktop || !connected)
        releaseKeys();
    for (Twin *w in twins.allValues)
        [w discard];
    [twins removeAllObjects];
    applying = NO;
    remoteMenus = nil;
    lastFront = nil;
    updateMenus();
}
static void resetWindows(void) {
    canListen = hostSupportsSync = NO;
    laneEpoch = 0;
    discardMirrors();
    resetDesktop();
    front = nil;
    desktopFocus = nil;
    video = nil;
    delivered = 0;
    extra = 0;
    latestSeq = 0;
    delivery = nil;
    note = nil;
    started = NO;
    updateMenus();
}
// Heartbeats share the control queue with video. A missing or late reply
// cannot safely be paired with another ping, so skip ambiguous samples.
typedef struct { double sent, sample, rtt; } Heartbeat;
static Heartbeat heartbeat;
static void pingSent(double t) {
    heartbeat.sent = heartbeat.sent ? -1 : t;
}
static void pongReceived(double t) {
    if (heartbeat.sent > 0 && t >= heartbeat.sent && t - heartbeat.sent < 1.3) {
        heartbeat.rtt = (t - heartbeat.sent) * 1000;
        heartbeat.sample = t;
    }
    heartbeat.sent = 0;
}
static NSString *roundTrip(double t) {
    if (!heartbeat.sample || t - heartbeat.sample > 4)
        return nil;
    return [NSString stringWithFormat:@"%.1f ms", heartbeat.rtt];
}
static Twin *availableMirror(void) {
    Twin *w = twins[front];
    if (w.ready && !w.miniaturized && ![w.row[@"hidden"] boolValue] &&
        (![w.row[@"parent"] unsignedIntValue] || w.parentWindow))
        return w;
    for (Twin *t in twins.allValues)
        if (t.ready && !t.miniaturized && ![t.row[@"hidden"] boolValue] && !MWTransient(t.row))
            return t;
    return nil;
}
static MWHomeMode homeMode(void) {
    if (!endpoint)
        return MWNeedsEndpoint;
    if (remoteLocked)
        return canViewLogin ? MWCanViewLogin : MWLocked;
    if (waiting)
        return MWConnecting;
    if (!connected)
        return nextTry > 0 ? MWRetrying : MWDisconnected;
    if (desktopTitle()) {
        if (desktopPending())
            return MWDesktopStarting;
        return desktopWindow() ? MWDesktopOpen : MWDesktopClosed;
    }
    if (!latestSeq)
        return MWDiscovering;
    if (!syncWindows)
        return MWNoDesktop;
    return availableMirror() ? MWMirrorsOnly : MWNoWindows;
}
static void displayStatus(void) {
    if (!status)
        return;
    MWHomeMode mode = homeMode();
    NSString *scope = syncWindows ? @"桌面与独立窗口" : @"仅桌面";
    NSString *hint = nil;
    if (connected && latestSeq && syncWindows) {
        unsigned ready = 0, control = 0, full = 0;
        for (Twin *w in twins.allValues) {
            ready += w.ready;
            control += [w.row[@"ax"] boolValue];
            full += [w.row[@"full"] boolValue];
        }
        scope = [NSString stringWithFormat:@"%@%lu 个独立窗口 · %u 个可控制",
                    desktopTitle() ? @"桌面 · " : @"", (unsigned long)twins.count, control];
        hint = [NSString stringWithFormat:@"%u 个窗口已就绪，%u 个全屏，%d 块扩展屏。可从「远程窗口」菜单切换。", ready, full, extra];
    }
    switch (mode) {
        case MWNeedsEndpoint:
            scope = @"—";
            hint = @"请先在远程 Mac 安装 MacWeave Host，再填写远程用户名和两台 Mac 的 IPv4 地址。";
            break;
        case MWDisconnected:
        case MWConnecting:
            hint = note.length ? note : state;
            break;
        case MWRetrying:
            hint = [NSString stringWithFormat:@"%@ · %.0f 秒后重新连接", state, MAX(0, ceil(nextTry - now()))];
            break;
        case MWLocked:
        case MWCanViewLogin:
            scope = @"已暂停共享";
            hint = canViewLogin ? @"可查看远程 Mac 的系统锁屏。解锁后将自动恢复连接。"
                                : @"远端未启用锁屏交互。请在远程 Mac 上解锁，随后会自动恢复连接。";
            break;
        case MWDiscovering: hint = @"正在获取远端共享信息…"; break;
        case MWNoDesktop:
            scope = @"主屏不可用";
            hint = @"请检查远端 Host 的主屏授权和排除列表，或开启窗口同步查看可共享的应用。";
            break;
        case MWNoWindows:
            hint = @"远端未提供桌面。可从「远程窗口」菜单还原隐藏的应用，或等待可共享窗口。";
            break;
        case MWMirrorsOnly: break;
        case MWDesktopStarting: hint = @"正在等待远程桌面的第一帧…"; break;
        case MWDesktopClosed: hint = @"连接仍在。双击上方设备或按 ⇧⌘D 打开桌面。"; break;
        case MWDesktopOpen:
            if (!syncWindows)
                hint = @"双击上方设备返回桌面。关闭桌面会保留连接，断开连接不会锁定远程 Mac。";
            break;
    }
    if (connected && note.length)
        hint = note;
    else if (connected && !syncWindows && !hostSupportsSync)
        hint = @"当前只显示桌面。旧版 Host 仍可能传输独立窗口，请更新远端应用。";
    [status renderDevice:endpoint mode:mode state:state sharing:scope video:connected ? delivery : nil
                 latency:connected ? roundTrip(now()) : nil hint:hint ?: @""];
}
void showStatus(void) {
    displayStatus();
    if (status.miniaturized)
        [status deminiaturize:nil];
    [status makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    updateMenus();
}
void desktopDidClose(void) {
    // Only a user close calls this path. Programmatic teardown clears the
    // desktop delegate before closing, including on lock and disconnect.
    Link *session = linkSession;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (connected && linkSession == session && !desktopWindow() && !shuttingDown && !isLocked()) {
            if (NSApp.active)
                showStatus();
            else
                [status orderFront:nil];
        }
    });
}
static NSMenuItem *add(NSMenu *menu, NSString *name, SEL action, NSString *key) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name action:action keyEquivalent:key];
    item.target = controller;
    [menu addItem:item];
    return item;
}
static NSMenu *sub(NSMenu *menu, NSString *name) {
    NSMenu *m = [[NSMenu alloc] initWithTitle:name];
    m.autoenablesItems = NO;
    m.allowsContextMenuPlugIns = NO;
    add(menu, name, NULL, @"").submenu = m;
    return m;
}
static void populate(NSMenu *m, NSArray *rows, Twin *w, NSArray *path, NSArray *names) {
    for (NSDictionary *d in rows) {
        if ([d[@"sep"] boolValue]) {
            [m addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSString *title = d[@"title"];
        if (!title.length)
            continue;
        NSArray *idx = [path arrayByAddingObject:d[@"n"]], *labels = [names arrayByAddingObject:title];
        NSMenuItem *item = add(m, title, NULL, @"");
        item.enabled = [d[@"enabled"] boolValue];
        item.state = [d[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        if (d[@"items"]) {
            NSMenu *child = [[NSMenu alloc] initWithTitle:title];
            child.autoenablesItems = NO;
            child.allowsContextMenuPlugIns = NO;
            item.submenu = child;
            populate(child, d[@"items"], w, idx, labels);
        } else if (path.count) {
            item.action = @selector(relay:);
            item.representedObject =
                @{@"path" : idx, @"labels" : labels, @"id" : w.row[@"id"], @"pid" : w.row[@"pid"]};
        }
    }
}
static void refreshPreferences(void) {
    if (!preferences)
        return;
    NSMutableDictionary *model = [@{
        @"peer":endpoint ? [NSString stringWithFormat:@"%@@%@", endpoint.user, endpoint.address] : @"尚未配置",
        @"state":state ?: @"未连接", @"connected":@(connected), @"waiting":@(waiting),
        @"verified":@(connected || remoteLocked), @"canEnroll":@(unlockAccountMatches && linkSession.unlockBinding.length == 44),
        @"enrolled":@(autoUnlock.enrolled), @"unlock":@(autoUnlock.enabled),
        @"sync":@(syncWindows), @"dock":@(MWDockEnabled()), @"fullscreen":@(!MWPreference(MWDesktopWindowed)),
        @"launch":@(!MWPreference(MWManualLaunch)), @"commands":@(!MWPreference(MWKeepShortcuts)),
        @"language":@(!MWPreference(MWKeepLanguage)), @"reverse":@(MWPreference(MWReverseScroll)),
        @"openDesktop":@(!MWPreference(MWManualDesktop)), @"profile":MWPreferredVideo(), @"videoSettings":@(hostSupportsVideo),
        @"available":@(MWTransferAvailable()), @"enabled":@(MWTransferEnabled()), @"busy":@(MWTransferBusy())
    } mutableCopy];
    if (hostPermissions)
        [model addEntriesFromDictionary:hostPermissions];
    [preferences refresh:model];
}
static void menus(void) {
    if (menuDepth > 0)
        return;
    dirty = NO;
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"MacWeave"];
    bar.autoenablesItems = NO;
    NSMenu *app = sub(bar, @"MacWeave");
    add(app, @"设置…", @selector(showSettings:), @",");
    add(app, @"主窗口", @selector(status:), @"");
    if (status.keyWindow || preferences.keyWindow)
        add(app, @"关闭窗口", @selector(closeLocal:), @"w");
    add(app, @"连接设置…", @selector(settings:), @"").enabled = !connected && !waiting;
    NSString *label = autoUnlock.enrolled && !autoUnlock.enabled ? @"连接时自动解锁（已暂停）…" : @"连接时自动解锁…";
    add(app, label, @selector(editUnlock:), @"").state =
        autoUnlock.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *sync = add(app, @"同步远程窗口", @selector(toggleWindowSync:), @"");
    sync.state = syncWindows ? NSControlStateValueOn : NSControlStateValueOff;
    sync.enabled = !waiting;
    NSMenuItem *icons = add(app, @"在程序坞中显示远程应用", @selector(toggleDock:), @"");
    icons.enabled = syncWindows;
    icons.state = syncWindows && MWDockEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    add(app, @"连接远程 Mac", @selector(connect:), @"").enabled = endpoint && !connected && !waiting;
    add(app, @"断开连接", @selector(stop:), @"").enabled = connected || waiting || nextTry > 0;
    [app addItem:NSMenuItem.separatorItem];
    Twin *w = keyTwin();
    // The desktop sends plain ⌘Q and ⌘H to the remote app in front.
    BOOL remoteApp = w.desktop && !MWPreference(MWKeepShortcuts);
    add(app, @"隐藏 MacWeave", @selector(hideApp:), remoteApp ? @"" : @"h");
    add(app, @"退出 MacWeave", @selector(quit:), remoteApp ? @"" : @"q");
    if (connected && syncWindows && canListen) {
        NSMenuItem *audio = add(app, audioToken ? @"停止收听" : @"收听当前应用的声音…", @selector(listen:), @"");
        audio.enabled = audioToken || (authorized(w) && !w.desktop && !MWTransient(w.row));
    }
    if (w && [front isEqual:w.row[@"id"]] && remoteMenus.count)
        populate(bar, remoteMenus, w, @[], @[]);
    NSMenu *list = sub(bar, @"远程窗口");
    if (desktopTitle()) {
        NSMenuItem *item = add(list, desktopTitle(), @selector(desktop:), @"d");
        item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
        item.state = w.desktop ? NSControlStateValueOn : NSControlStateValueOff;
        if (w.desktop)
            add(list, @"关闭桌面窗口", @selector(closeDesktop:), remoteApp ? @"" : @"w");
    }
    BOOL fullScreen = w.desktop ? !!(w.styleMask & NSWindowStyleMaskFullScreen) : [w.row[@"full"] boolValue];
    NSMenuItem *full = add(list, fullScreen ? @"退出全屏" : @"进入全屏", @selector(full:), @"f");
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
        NSMenuItem *item = add(list, label, @selector(pick:), @"");
        item.representedObject = t.row[@"id"];
        item.state = t == w ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (connected)
        MWTransferMenu(sub(bar, @"传送"));
    NSApp.mainMenu = bar;
    if (preferences.visible)
        refreshPreferences();
}
static void stopViewing(void) {
    MWTransferStop();
    if (activity) {
        [NSProcessInfo.processInfo endActivity:activity];
        activity = nil;
    }
    connected = NO;
    resetWindows();
    live = 0;
    lastFrame = 0;
}
static BOOL presentLogin(void) {
    if (!remoteLocked || !canViewLogin || !linkSession || shuttingDown || isLocked())
        return NO;
    if (!loginWindow) {
        loginWindow = [[MWLoginWindow alloc] initWithLink:linkSession target:controller];
        if (!loginWindow)
            return NO;
        loginWindow.delegate = controller;
    }
    [loginWindow makeKeyAndOrderFront:nil];
    [status orderOut:nil];
    return YES;
}
static void awaitUnlock(NSDictionary *packet, BOOL initial) {
    remoteLocked = YES;
    canViewLogin = [packet[@"loginView"] isEqual:@YES] && [packet[@"loginVideo"] isEqual:@YES];
    waiting = YES;
    tries = 0;
    state = @"远程 Mac 已锁屏";
    [linkSession pauseInput];
    stopViewing();
    // Do not wake the remote display or take focus behind another application.
    [preferences orderOut:nil];
    if (NSApp.active && presentLogin()) {
        if (initial && unlockAccountMatches && [autoUnlock matches:linkSession.unlockBinding])
            [loginWindow prepareAutoUnlock:autoUnlock];
        return;
    }
    displayStatus();
    if (NSApp.active)
        [status makeKeyAndOrderFront:nil];
    else
        [status orderFront:nil];
}
static void disconnect(void) {
    heartbeat = (Heartbeat){0};
    hostPermissions = nil;
    hostSupportsVideo = returnToDesktop = NO;
    loginWindow.delegate = nil;
    [loginWindow close];
    loginWindow = nil;
    unlockAccountMatches = foregroundConnect = NO;
    resumeBinding = nil;
    canViewLogin = NO;
    waiting = NO;
    remoteLocked = NO;
    nextTry = 0;
    [linkSession close];
    linkSession = nil;
    stopViewing();
    lastBeat = 0;
}
static void start(BOOL explicitConnect) {
    if (waiting || connected || shuttingDown)
        return;
    if (isLocked()) {
        state = @"本机已锁定";
        paused = YES;
        return;
    }
    paused = NO;
    if (explicitConnect && status && !status.visible && NSApp.active)
        showStatus();
    if (!endpoint) {
        state = @"连接另一台 Mac";
        showStatus();
        return;
    }
    note = nil;
    state = @"正在连接远程 Mac…";
    nextTry = 0;
    waiting = YES;
    foregroundConnect = explicitConnect;
    if (explicitConnect)
        resumeBinding = nil;
    lastBeat = now();
    sampleTime = now();
    linkSession = [Link new];
    linkSession.delegate = controller;
    [linkSession openEndpoint:endpoint syncWindows:syncWindows];
    updateMenus();
    displayStatus();
}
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
static void launchConnection(BOOL direct) {
    if (MWPreference(MWManualLaunch) || (!direct && autoUnlock.enabled)) {
        state = @"等待主动连接";
        note = autoUnlock.enabled ? @"点「连接远程 Mac」后，才会在需要时使用钥匙串自动解锁。"
                                  : @"点「连接远程 Mac」开始连接。";
        displayStatus();
        return;
    }
    start(direct);
}
static void fail(NSString *message, BOOL retry) {
    disconnect();
    state = message;
    if (retry && tries < 3 && !isLocked()) {
        int delay = 2 << tries++;
        nextTry = now() + delay;
    }
    if (isLocked() || shuttingDown)
        return;
    if (NSApp.active)
        showStatus();
    else {
        displayStatus();
        [status orderFront:nil];
    }
}
static void listing(NSDictionary *msg) {
    live = now();
    BOOL hadDesktop = desktopWindow() != nil;
    desktopList(msg[@"desktop"], linkSession, endpoint.user);
    if (hadDesktop && !desktopTitle() && !syncWindows && !status.visible && !preferences.visible)
        [status orderFront:nil];
    latestSeq = [msg[@"seq"] intValue];
    applying = YES;
    NSNumber *selected = msg[@"front"];
    if (![front isEqual:selected]) {
        hideCandidates();
        front = selected;
        remoteMenus = nil;
        updateMenus();
        if (armed.desktop)
            applied = nil;
        else if (armed && ![armed.row[@"id"] isEqual:selected] && now() - lastRequest > .65)
            releaseKeys();
    }
    // The desktop has its own input route. Keep its checked identity even
    // when there is no mirror, and support older hosts with only a row list.
    NSArray *rows = msg[@"rows"];
    NSNumber *pid = msg[@"focusPID"];
    if (!pid)
        for (NSDictionary *row in rows)
            if ([row[@"id"] isEqual:front]) {
                pid = row[@"pid"];
                break;
            }
    desktopFocus = front && pid.intValue > 1 ? @{@"id":front, @"pid":pid} : nil;
    video = msg[@"video"];
    extra = [msg[@"extra"] intValue];
    if (!syncWindows || [msg[@"syncWindows"] isEqual:@NO]) {
        applying = NO;
        return;
    }
    for (NSDictionary *r in rows) {
        NSNumber *k = r[@"id"];
        if (!k || [k isEqual:@(MWDesktopID)] || !goodRect(unpack(r[@"rect"])))
            continue;
        Twin *w = twins[k];
        if (w && (![r[@"pid"] isEqual:w.row[@"pid"]] || MWTransient(r) != MWTransient(w.row))) {
            [w discard];
            w = nil;
            [twins removeObjectForKey:k];
        }
        if (!w) {
            w = createTwin(r);
            w.birth = latestSeq;
            twins[k] = w;
            updateMenus();
        }
        if (![w.row isEqual:r])
            updateMenus();
        [w applyRow:r];
    }
    for (Twin *w in twins.allValues)
        if (!w.changing && ((MWTransient(w.row) && w.seen < live) || now() - w.seen > 1.25)) {
            [twins removeObjectForKey:w.row[@"id"]];
            [w discard];
            updateMenus();
        }
    syncChildWindows(twins);
    applying = NO;
    updateDock();
}
static double coldUntil;
static void hintVisibleWindow(void) {
    static double lastHint;
    static uint32_t old;
    if (!NSApp.active || isLocked() || status.keyWindow || preferences.keyWindow || !started)
        return;
    // Occlusion changes during a Space transition, sometimes before the
    // destination window becomes key. Prefer it over a regular secondary.
    Twin *second = nil;
    for (Twin *t in twins.allValues) {
        if ([t.row[@"id"] isEqual:video[@"id"]] || !t.visible || t.miniaturized ||
            !(t.occlusionState & NSWindowOcclusionStateVisible) || [t.row[@"hidden"] boolValue])
            continue;
        if (t.keyWindow || [t.row[@"full"] boolValue]) {
            second = t;
            break;
        }
        if (!second || t.frame.size.width * t.frame.size.height > second.frame.size.width * second.frame.size.height)
            second = t;
    }
    unsigned key = [second.row[@"id"] unsignedIntValue];
    if (key && (key != old || now() - lastHint > .38)) {
        transmit(second, @"preheat", nil);
        lastHint = now();
    }
    old = key;
}
// Opening AppKit windows on an adjacent Space during a fullscreen transition
// can bring the desktop forward. Let the initial window set settle first.
static void position(void) {
    if (!connected || applying || menuDepth)
        return;
    if (!NSApp.active) {
        if (stageBackgroundDesktop())
            displayStatus();
        return;
    }
    if (preferences.keyWindow || NSApp.modalWindow)
        return;
    syncChildWindows(twins);
    Twin *w = twins[front];
    BOOL ready = YES;
    for (Twin *t in twins.allValues)
        if (!t.ready && ![t.row[@"hidden"] boolValue] && ![t.row[@"mini"] boolValue]) {
            ready = NO;
            break;
        }
    if (desktopNeedsForeground()) {
        if (!desktopWindow().ready)
            return;
        if (!started && !ready && now() - desktopWindow().seen < MIN(2., .32 + .16 * twins.count))
            return;
        started = YES;
        lastFront = front;
        coldUntil = now() + 1.1;
        showDesktop();
        return;
    }
    if (status.keyWindow && (started || desktopTitle()))
        return;
    if (desktopLive() || desktopSpaceActive())
        lastFront = front;
    finishDesktopRestore(w);
    if ([w.row[@"parent"] unsignedIntValue] && !w.parentWindow)
        w = nil;
    if (!w && !started)
        for (Twin *t in twins.allValues)
            if (t.ready && !t.miniaturized && ![t.row[@"hidden"] boolValue] && !MWTransient(t.row)) {
                w = t;
                break;
            }
    if (!started && w.ready) {
        started = YES;
        coldUntil = now() + MIN(3.0, .32 + .16 * twins.count);
        applying = YES;
        for (Twin *t in twins.allValues)
            if (t.ready && t.visible && t != w)
                [t orderFront:nil];
        raiseLocally(w);
        applying = NO;
        lastFront = w.row[@"id"];
    } else if (started && w.ready && ![front isEqual:lastFront] && !status.keyWindow && now() - lastRequest > .32) {
        lastFront = front;
        raiseLocally(w);
    }
    if (!desktopLive() && !desktopSpaceActive() && (ready || now() > coldUntil)) {
        for (Twin *t in twins.allValues)
            if (t != w)
                [t alignFullscreen];
        [w alignFullscreen];
    }
    if (dirty)
        menus();
    if (armed)
        syncLanguage(armed);
}
@interface Controller : NSObject <NSApplicationDelegate, NSWindowDelegate, LinkEvents>
@end
@implementation Controller
- (void)desktop:(id)sender {
    showDesktop();
}
- (void)closeDesktop:(id)sender {
    [desktopWindow() performClose:nil];
}
- (void)closeLocal:(id)sender {
    NSWindow *key = NSApp.keyWindow;
    if (key && (key == status || key == preferences))
        [key performClose:nil];
}
- (void)windowDidBecomeKey:(NSNotification *)note { updateMenus(); }
- (void)windowDidResignKey:(NSNotification *)note { updateMenus(); }
- (void)status:(id)sender {
    if (shuttingDown || isLocked())
        return;
    returnToDesktop = NO;
    [preferences orderOut:nil];
    showStatus();
}
- (void)showSettings:(id)sender {
    if (shuttingDown || isLocked())
        return;
    releaseKeys();
    if (!preferences) {
        preferences = [[MWSettingsWindow alloc] initWithTarget:self];
        preferences.delegate = self;
    }
    refreshPreferences();
    if (!preferences.visible)
        [preferences center];
    [preferences makeKeyAndOrderFront:nil];
}
- (void)changeSetting:(NSControl *)control {
    if (!preferences.keyWindow || shuttingDown || isLocked())
        return;
    if (control.tag >= MWResolution && control.tag <= MWResetVideo) {
        NSMutableDictionary *profile = [MWPreferredVideo() mutableCopy];
        if (control.tag == MWResetVideo)
            profile = [MWDefaultVideoProfile() mutableCopy];
        else {
            NSString *key = @[@"edge", @"fps", @"quality"][control.tag - MWResolution];
            profile[key] = [(NSPopUpButton *)control selectedItem].representedObject;
        }
        if (!MWValidVideoProfile(profile))
            return;
        MWSetPreferredVideo(profile);
        if (connected && hostSupportsVideo)
            [linkSession post:@{@"op":@"videoProfile", @"profile":profile}];
    } else if (control.tag == MWClipboard || control.tag == MWFile) {
        MWToggleTransfer(control.tag == MWClipboard ? MWTransferText : MWTransferFiles);
    } else {
        BOOL on = [(NSSwitch *)control state] == NSControlStateValueOn;
        switch (control.tag) {
            case MWLaunch: MWSetPreference(MWManualLaunch, !on); break;
            case MWDesktopOnConnect: MWSetPreference(MWManualDesktop, !on); break;
            case MWDesktopFull: MWSetPreference(MWDesktopWindowed, !on); break;
            case MWInputSource: MWSetPreference(MWKeepLanguage, !on); applied = nil; break;
            case MWCommandKeys: MWSetPreference(MWKeepShortcuts, !on); break;
            case MWScroll: MWSetPreference(MWReverseScroll, on); break;
        }
    }
    refreshPreferences();
}
- (void)hideApp:(id)sender {
    [NSApp hide:nil];
}
- (void)editUnlock:(id)sender {
    Link *original = linkSession;
    MWEditAutoUnlock(autoUnlock, endpoint, ^NSString *{
        return original == linkSession && unlockAccountMatches && (connected || remoteLocked)
            ? original.unlockBinding : nil;
    });
    updateMenus();
}
- (void)settings:(id)sender {
    if (connected || waiting || isLocked())
        return;
    nextTry = 0;
    note = nil;
    updateMenus();
    MWEndpoint *updated = [status editEndpoint:endpoint];
    if (!updated)
        return;
    endpoint = updated;
    [preferences close];
    tries = 0;
    start(YES);
}
- (void)viewLogin:(id)sender {
    presentLogin();
}
- (void)windowWillClose:(NSNotification *)notification {
    if (preferences && notification.object == preferences) {
        BOOL reveal = returnToDesktop && connected && !syncWindows;
        returnToDesktop = NO;
        if (reveal && !shuttingDown && !isLocked()) {
            if (desktopTitle() && (desktopWindow() || !MWPreference(MWManualDesktop)))
                showDesktop();
            else
                showStatus();
        }
        return;
    }
    // Keep the dismissed viewer until disconnect. Activating the app alone
    // must not re-open a login window the user deliberately closed.
    if (notification.object != loginWindow || !remoteLocked || shuttingDown || isLocked())
        return;
    displayStatus();
    if (NSApp.active)
        [status makeKeyAndOrderFront:nil];
    else
        [status orderFront:nil];
}
- (void)connect:(id)sender {
    if (!endpoint) {
        [self settings:sender];
        return;
    }
    if (!connected) {
        tries = 0;
        start(YES);
        return;
    }
    if (desktopTitle())
        showDesktop();
    else if (syncWindows)
        raiseLocally(availableMirror());
}
- (void)stop:(id)sender {
    if (!connected && !waiting && nextTry <= 0)
        return;
    disconnect();
    state = @"已断开";
    showStatus();
}
- (void)quit:(id)sender {
    [NSApp terminate:nil];
}
- (void)pick:(NSMenuItem *)item {
    pickWindow(twins[item.representedObject]);
}
- (void)listen:(id)sender {
    if (audioToken) {
        stopAudio();
        return;
    }
    Twin *w = keyTwin();
    if (!canListen || !authorized(w) || w.desktop || MWTransient(w.row))
        return;
    NSAlert *ask = [NSAlert new];
    ask.messageText = @"收听当前远程应用的声音？";
    ask.informativeText = @"会播放此应用所有窗口的声音。切换焦点或断开连接时停止，不使用麦克风。";
    [ask addButtonWithTitle:@"取消"];
    [ask addButtonWithTitle:@"收听"];
    if (ask.runModal != NSAlertSecondButtonReturn || !canListen || !authorized(w) || twins[front] != w)
        return;
    MWAudioPlayer *player = [MWAudioPlayer new];
    if (![player start]) {
        note = @"没有可用的音频输出。";
        showStatus();
        return;
    }
    audioPlayer = player;
    audioWindow = w;
    audioToken = NSUUID.UUID.UUIDString;
    transmit(w, @"appAudio", @{@"token" : audioToken});
    updateMenus();
}
- (void)toggleWindowSync:(id)sender {
    if (waiting || remoteLocked || shuttingDown)
        return;
    syncWindows = !syncWindows;
    [NSUserDefaults.standardUserDefaults setBool:!syncWindows forKey:MWDisableWindowSync];
    if (connected) {
        if (!syncWindows)
            discardMirrors();
        if (hostSupportsSync)
            [linkSession post:@{@"op":@"syncWindows", @"enabled":@(syncWindows)}];
        if (!syncWindows) {
            if (preferences.keyWindow) {
                returnToDesktop = YES;
            } else if (desktopTitle() && (desktopWindow() || !MWPreference(MWManualDesktop))) {
                showDesktop();
            } else {
                showStatus();
            }
        } else {
            returnToDesktop = NO;
            if (!desktopWindow())
                started = NO;
        }
    }
    updateMenus();
    displayStatus();
}
- (void)toggleDock:(id)sender {
    if (!syncWindows)
        return;
    MWSetDockEnabled(!MWDockEnabled());
    updateDock();
    updateMenus();
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (remoteLocked && !loginWindow)
        presentLogin();
    completeDockSelection();
}
- (void)full:(id)sender {
    [keyTwin() toggleFullScreen:nil];
}
- (void)relay:(NSMenuItem *)sender {
    Twin *w = keyTwin();
    NSDictionary *m = sender.representedObject;
    if (sender.enabled && [w.row[@"id"] isEqual:m[@"id"]] && [w.row[@"pid"] isEqual:m[@"pid"]])
        command(w, @"menu", m);
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    signal(SIGPIPE, SIG_IGN);
    syncWindows = ![NSUserDefaults.standardUserDefaults boolForKey:MWDisableWindowSync];
    twins = [NSMutableDictionary dictionary];
    NSURL *helpers = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers"];
    dock = [[MWDock alloc] initWithHelpers:helpers pick:^(pid_t pid, NSNumber *window, NSNumber *owner) {
        Twin *w = twins[window];
        if (!connected || remoteLocked || ![w.row[@"pid"] isEqual:owner] || isLocked())
            return;
        NSRunningApplication *source = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!source || source.terminated)
            return;
        pendingDockWindow = w;
        dockDeadline = now() + 1.;
        if (NSApp.active)
            completeDockSelection();
        else if (![NSRunningApplication.currentApplication activateFromApplication:source options:0])
            pendingDockWindow = nil;
    }];
    dock.requestIcon = ^(NSDictionary *request) {
        if (connected && !remoteLocked && !isLocked())
            [linkSession post:request];
    };
    endpoint = [MWEndpoint readFromURL:MWEndpoint.settingsURL];
    autoUnlock = [MWAutoUnlock new];
    status = [[MWConnectionPanel alloc] initWithTarget:controller];
    status.delegate = self;
    menus();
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
    showStatus();
    launchConnection(direct);
    repeat(.1, ^{
        if ((waiting || connected || nextTry > 0) && isLocked()) {
            [preferences orderOut:nil];
            disconnect();
            paused = YES;
            state = @"本机锁屏后已断开";
            return;
        }
        if (paused && !isLocked()) {
            paused = NO;
            showStatus();
        }
        if (nextTry && now() >= nextTry)
            start(NO);
        if (waiting && now() - lastBeat > 12) {
            fail(@"连接远程 Mac 超时", YES);
            return;
        }
        [loginWindow tick];
        if (connected || remoteLocked) {
            static double ping;
            if (now() - ping > 1.3) {
                ping = now();
                if (connected)
                    pingSent(ping);
                [linkSession post:@{@"op" : @"ping"}];
            }
        }
        if (connected) {
            if (now() - lastBeat > 7 || (live && now() - live > 10)) {
                fail(@"远端暂无响应", YES);
                return;
            }
            if (now() - sampleTime > 1.75) {
                if (delivered && video[@"width"] && [video[@"epoch"] unsignedIntValue] == laneEpoch) {
                    delivery = [NSString stringWithFormat:@"HEVC  ·  %@ × %@  ·  %.1f fps", video[@"width"],
                                                           video[@"height"], delivered / (now() - sampleTime)];
                    Twin *target = [video[@"id"] isEqual:@(MWDesktopID)] ? desktopWindow() : twins[video[@"id"]];
                    [target.contentView setAccessibilityHelp:delivery];
                }
                delivered = 0;
                sampleTime = now();
            }
            updateDesktopMode();
            if (audioToken && (!authorized(audioWindow) || audioWindow != twins[front]))
                stopAudio();
            hintVisibleWindow();
            position();
        }
        if (dirty)
            menus();
        if (status.visible && !status.miniaturized && (status.occlusionState & NSWindowOcclusionStateVisible))
            displayStatus();
    });
}
- (NSMenu *)applicationDockMenu:(NSApplication *)app {
    NSMenu *menu = [NSMenu new];
    add(menu, @"主窗口", @selector(status:), @"");
    if (connected && desktopTitle())
        add(menu, desktopTitle(), @selector(desktop:), @"");
    add(menu, @"设置…", @selector(showSettings:), @"");
    return menu;
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    // A reopen is navigation only. Do not start SSH or arm login here.
    [self status:nil];
    return NO;
}
- (void)applicationWillResignActive:(NSNotification *)n {
    foregroundConnect = NO;
    resumeBinding = nil;
    releaseKeys();
}
- (void)applicationWillTerminate:(NSNotification *)n {
    shuttingDown = YES;
    disconnect();
}
- (void)linkFailed:(NSString *)message {
    fail(message, YES);
}
- (void)receive:(NSDictionary *)m {
    NSString *event = m[@"event"];
    if ([event isEqual:@"hostStopped"]) {
        fail(@"远程 Mac 已断开连接", NO);
        return;
    }
    if (remoteLocked) {
        [loginWindow receiveLogin:m];
        if ([event isEqual:@"pong"])
            lastBeat = now();
        if ([event isEqual:@"unlocked"]) {
            // Retire the old decoder and input queue. The new host instance
            // rechecks permissions, session ownership and the screen lock.
            NSString *binding = loginWindow.autoUnlockConfirmed ? linkSession.unlockBinding : nil;
            disconnect();
            resumeBinding = binding;
            resumeDeadline = now() + 5;
            state = @"远程 Mac 已解锁，正在恢复窗口…";
            nextTry = now() + .65;
            displayStatus();
            if (status && !status.visible)
                [status orderFront:nil];
        }
        return;
    }
    lastBeat = now();
    if (waiting && [event isEqual:@"hello"]) {
        if ([m[@"v"] intValue] != MWProtocolVersion) {
            fail(@"请更新两端应用", NO);
            return;
        }
        if ([m[@"busy"] boolValue]) {
            fail(@"远程 Mac 已有其他连接", YES);
            return;
        }
        if (![m[@"ax"] boolValue] || ![m[@"sc"] boolValue]) {
            fail([m[@"locked"] boolValue] ? @"请先在远端解锁，再检查录屏和辅助功能授权"
                                          : @"请在远端检查录屏和辅助功能授权", NO);
            return;
        }
        hostSupportsVideo = [m[@"videoSettings"] isEqual:@YES];
        hostPermissions = hostSupportsVideo ? @{
            @"desktop":@([m[@"shareDesktop"] isEqual:@YES]), @"login":@([m[@"loginVideo"] isEqual:@YES]),
            @"audio":@([m[@"allowAudio"] isEqual:@YES])
        } : nil;
        unlockAccountMatches = [endpoint.user isEqual:m[@"unlockAccount"]];
        BOOL handoff = [resumeBinding isEqual:linkSession.unlockBinding] && unlockAccountMatches &&
                       now() < resumeDeadline && NSApp.active && !isLocked();
        resumeBinding = nil;
        BOOL initial = foregroundConnect;
        foregroundConnect = NO;
        if ([m[@"locked"] boolValue]) {
            if ([m[@"holding"] isEqual:@YES])
                awaitUnlock(m, initial);
            else
                fail(@"请先解锁远程 Mac 或更新 MacWeave Host", NO);
            return;
        }
        tries = 0;
        waiting = NO;
        connected = YES;
        hostSupportsSync = [m[@"windowSync"] isEqual:@YES];
        if (handoff)
            [linkSession post:@{@"op":@"unlockHandoff"}];
        MWTransferStart(linkSession, m[@"transfer"]);
        canListen = [m[@"appAudio"] isEqual:@YES];
        activity =
            [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                         reason:@"显示远程应用窗口"];
        state = @"已连接远程 Mac";
        updateMenus();
        return;
    }
    if (!connected)
        return;
    if ([event isEqual:@"pong"]) {
        pongReceived(lastBeat);
        return;
    }
    if ([event isEqual:@"locked"]) {
        awaitUnlock(m, NO);
        return;
    }
    if ([event isEqual:@"audioStopped"] && [audioToken isEqual:m[@"token"]]) {
        stopAudio();
        return;
    }
    if ([event isEqual:@"appAudio"]) {
        if ([audioToken isEqual:m[@"token"]] && [front isEqual:m[@"id"]] && audioWindow == twins[front] &&
            authorized(audioWindow))
            [audioPlayer play:m[@"pcm"]];
        return;
    }
    if ([event isEqual:@"transfer"]) {
        MWTransferReceive(m);
        return;
    }
    if ([event isEqual:@"error"]) {
        fail(@"远端窗口采集失败", YES);
        return;
    }
    if (syncWindows && [event isEqual:@"candidates"] && connected && [m[@"id"] isEqual:front] && armed == twins[front])
        showCandidates(armed, m);
    if (syncWindows && [event isEqual:@"dockIcon"] && MWDockEnabled() && !isLocked()) {
        [dock receiveIcon:m];
        return;
    }
    if ([event isEqual:@"list"])
        listing(m);
    if ([event isEqual:@"menus"] && [front isEqual:m[@"id"]] && [twins[front].row[@"pid"] isEqual:m[@"pid"]]) {
        remoteMenus = m[@"items"];
        updateMenus();
    }
    if ([event isEqual:@"fallback"])
        note = @"视频编码暂不可用，正在更新预览。";
    if ([event isEqual:@"ack"] && ![m[@"result"] isEqual:@"ok"] && ![m[@"result"] isEqual:@"performed"] &&
        ![m[@"op"] isEqual:@"up"])
        note = @"上次操作未通过，请重新选中目标窗口。";
}
- (void)preview:(NSData *)data header:(MWHeader)h {
    if (h.wid == MWDesktopID) {
        if (connected && !isLocked())
            desktopPreview(data, h.epoch);
        return;
    }
    Twin *w = twins[@(h.wid)];
    if (!connected || !w || h.epoch < w.birth || isLocked())
        return;
    if (w.epoch && [video[@"id"] isEqual:@(h.wid)] && now() - lastFrame < 1.8)
        return;
    [w still:data];
}
- (void)present:(CMSampleBufferRef)s header:(MWHeader)h {
    if (h.kind == MWLoginVideo) {
        if (remoteLocked && canViewLogin && !shuttingDown && h.wid == MWLoginID)
            [loginWindow present:s epoch:h.epoch sequence:h.sequence];
        return;
    }
    if (remoteLocked || h.kind != MWVideo)
        return;
    Twin *w = h.wid == MWDesktopID ? desktopWindow() : twins[@(h.wid)];
    if (h.wid == MWDesktopID && (!desktopLive() || isLocked()))
        return;
    if (!w || w.epoch > h.epoch || !connected)
        return;
    if (h.epoch < laneEpoch)
        return;
    if (laneEpoch != h.epoch) {
        delivered = 0;
        sampleTime = now();
    }
    w.epoch = h.epoch;
    laneEpoch = h.epoch;
    [w presentSample:s];
    delivered++;
    lastFrame = now();
}
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        controller = [Controller new];
        NSApp.delegate = controller;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
        return 0;
    }
}
