// One controller per saved Mac: connection, heartbeat, window state, focus and input routing.
#import "Controller.h"
#import "Library.h"
#import "Pointer.h"
#import "CandidateStrip.h"
#import "Language.h"
#import "SettingsWindow.h"
#import "Preferences.h"
#import "DockPipe.h"


@implementation Controller
- (instancetype)init {
    if ((self = [super init])) {
        syncWindows = YES;
        desktopView = [MWDesktopView new];
        desktopView.owner = self;
    }
    return self;
}
- (MWDesktopView *)desktopView { return desktopView; }
- (MWTransferUI *)transfers { return transfers; }
- (BOOL)isSelected { return controller == self; }
- (NSString *)displayName {
    for (MWDevice *other in library.store.devices)
        if (other != device && [other.name isEqual:device.name])
            return [NSString stringWithFormat:@"%@ (%@@%@)", device.name, endpoint.user, endpoint.address];
    return device.name ?: endpoint.user.capitalizedString ?: @"远程 Mac";
}
- (NSString *)peer {
    if (!endpoint)
        return @"尚未配置";
    return [NSString stringWithFormat:@"%@ · %@@%@", device.name ?: @"远程 Mac", endpoint.user, endpoint.address];
}
- (NSUserDefaults *)defaults {
    return device.defaults ?: NSUserDefaults.standardUserDefaults;
}
- (BOOL)preference:(NSString *)key {
    return [self.defaults boolForKey:key];
}
- (NSDictionary *)profile {
    NSDictionary *p = [device.defaults dictionaryForKey:MWVideoPreference];
    return MWValidVideoProfile(p) ? p : MWDefaultVideoProfile();
}
- (void)setup:(MWDevice *)entry {
    device = entry;
    endpoint = entry.endpoint;
    state = @"未连接";
    if (entry)
        autoUnlock = [[MWAutoUnlock alloc] initWithDefaults:entry.unlockDefaults keychain:NULL];
    syncWindows = ![self preference:MWDisableWindowSync];
    twins = [NSMutableDictionary dictionary];
    NSURL *helpers = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers"];
    __weak Controller *weak = self;
    dock = [[MWDock alloc] initWithHelpers:helpers pick:^(pid_t pid, NSNumber *window, NSNumber *owner) {
        Controller *peer = weak;
        if (!peer)
            return;
        Twin *w = peer->twins[window];
        if (!peer->connected || peer->remoteLocked || ![w.row[@"pid"] isEqual:owner] || isLocked())
            return;
        NSRunningApplication *source = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!source || source.terminated)
            return;
        [peer activateSession];
        peer->pendingDockWindow = w;
        peer->dockDeadline = now() + 1.;
        if (NSApp.active) {
            [peer updateVisibility];
            [peer completeDockSelection];
        } else if (![NSRunningApplication.currentApplication activateFromApplication:source options:0])
            peer->pendingDockWindow = nil;
    }];
    dock.requestIcon = ^(NSDictionary *request) {
        Controller *peer = weak;
        if (peer && peer->connected && !peer->remoteLocked && !isLocked())
            [peer->linkSession post:request];
    };
}
// Demote the old session before enabling the new one. Never transfer a login
// countdown, pressed keys, transfer confirmation or an audio subscription.
- (void)activateSession {
    if (self.isSelected || shuttingDown || isLocked())
        return;
    Controller *previous = controller;
    [previous applicationWillResignActive:nil];
    [previous retireLogin];
    previous.transfers.selected = NO;
    preferences.delegate = nil;
    [preferences close];
    preferences = nil;
    controller = self;
    [previous updateVisibility];
    transfers.selected = YES;
    [self updateVisibility];
    updateMenus();
    [self displayStatus];
}
- (void)updateVisibility {
    if (!connected || lockDeadline)
        return;
    BOOL background = !self.isSelected || !NSApp.active;
    if (supportsVisibility && sentBackground != background) {
        sentBackground = background;
        // New input waits for the host to acknowledge this selection and
        // for a fresh frame. Older video can still be in the decode queue.
        if (background) {
            retiredVideo = MAX(laneEpoch, [video[@"epoch"] unsignedIntValue]);
        } else {
            retiredPreview = latestSeq;
        }
        visibilityTicket = background ? nil : NSUUID.UUID.UUIDString;
        visibilityDeadline = now() + 7;
        [linkSession post:@{@"op":@"visibility", @"background":@(background), @"token":visibilityTicket ?: @""}];
        for (Twin *w in twins.allValues)
            w.currentFrame = NO;
        delivered = 0;
        sampleTime = now();
    }
    [desktopView updateDesktopMode];
}
- (NSString *)summary {
    if (remoteLocked)
        return @"已锁屏";
    if (connected)
        return @"已连接";
    if (nextTry)
        return @"正在重连";
    return waiting ? @"正在连接" : @"未连接";
}
- (void)tick {
    if ((waiting || connected || nextTry > 0) && isLocked()) {
        if (self.isSelected)
            [preferences orderOut:nil];
        [self disconnect];
        paused = YES;
        state = @"本机锁屏后已断开";
        return;
    }
    if (paused && !isLocked()) {
        paused = NO;
        [self showStatus];
    }
    if (nextTry && now() >= nextTry)
        [self start:NO];
    if (waiting && now() - lastBeat > 12) {
        [self fail:@"连接远程 Mac 超时" retry:YES];
        return;
    }
    if (lockDeadline && now() > lockDeadline) {
        [self fail:@"未确认远端锁定" retry:NO];
        return;
    }
    if ([self previewInFront]) {
        if (!loginPreview)
            loginPreview = [[MWLoginPreview alloc] initWithLink:linkSession panel:status];
        [loginPreview tick];
    } else {
        [self endLoginPreview];
    }
    if (self.isSelected)
        [loginWindow tick];
    if (connected || remoteLocked) {
        if (now() - ping > 1.3) {
            ping = now();
            if (connected)
                [self pingSent:ping];
            [linkSession post:@{@"op" : @"ping"}];
        }
    }
    if (connected) {
        if (now() - lastBeat > 7 || (live && now() - live > 10) || (visibilityTicket && now() > visibilityDeadline)) {
            [self fail:@"远端暂无响应" retry:YES];
            return;
        }
        if (now() - sampleTime > 1.75) {
            if (delivered && video[@"width"] && [video[@"epoch"] unsignedIntValue] == laneEpoch) {
                delivery = [NSString stringWithFormat:@"HEVC  ·  %@ × %@  ·  %.1f fps", video[@"width"],
                                                       video[@"height"], delivered / (now() - sampleTime)];
                Twin *target = [video[@"id"] isEqual:@(MWDesktopID)] ? [desktopView desktopWindow] : twins[video[@"id"]];
                [target.contentView setAccessibilityHelp:delivery];
            }
            delivered = 0;
            sampleTime = now();
        }
        [self updateVisibility];
        if (audioToken && (![self authorized:audioWindow] || audioWindow != twins[front]))
            [self stopAudio];
        [self hintVisibleWindow];
        [self position];
    }
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    // A reopen is navigation only. Do not start SSH or arm login here.
    [self status:nil];
    return NO;
}
- (void)applicationWillResignActive:(NSNotification *)n {
    foregroundConnect = NO;
    resumeBinding = nil;
    [self endLoginPreview];
    [self releaseKeys];
}
- (void)afterTransition:(Twin *)changed {
    double mark = lastRequest;
    later(.62, ^{
        Twin *target = twins[front];
        if (!connected || !self.isSelected || !NSApp.active || !target.ready || target.changing || target.miniaturized ||
            status.keyWindow || preferences.keyWindow || [desktopView desktopLive] || !changed.row || lastRequest != mark || menuDepth)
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
- (void)stopAudio {
    if (!audioToken)
        return;
    [linkSession post:@{@"op" : @"mute"}];
    [audioPlayer stop];
    audioToken = nil;
    audioPlayer = nil;
    audioWindow = nil;
    updateMenus();
}
- (void)releaseKeys {
    [self stopAudio];
    if (self.isSelected)
        hideCandidates();
    if (armed)
        [linkSession post:@{@"op" : @"release"}];
    applied = nil;
    armed = nil;
}
- (BOOL)keyboardPaused {
    return secureInput;
}
- (BOOL)authorized:(Twin *)w {
    if (lockDeadline || sentBackground || visibilityTicket || !w || w.session != self ||
        !self.isSelected || !NSApp.active || !w.keyWindow || !w.ready || w.changing || w.miniaturized ||
        !connected || now() - live >= 1.7 || isLocked())
        return NO;
    if (w.desktop)
        return w == [desktopView desktopWindow] && [desktopView desktopReadyForInput:video];
    if (!syncWindows || !w.currentFrame || twins[w.row[@"id"]] != w || ([w.row[@"parent"] unsignedIntValue] && !w.parentWindow))
        return NO;
    return ![desktopView desktopLive] && [w.row[@"ax"] boolValue] && [w.row[@"id"] isEqual:front] && now() - w.seen < 1.7;
}
- (void)transmit:(Twin *)w op:(NSString *)op data:(NSDictionary *)data {
    if (w.desktop) {
        [desktopView desktopEvent:op data:data focused:desktopFocus];
        return;
    }
    if (!syncWindows || !w.row)
        return;
    NSMutableDictionary *m = [@{@"op" : op, @"id" : w.row[@"id"], @"pid" : w.row[@"pid"]} mutableCopy];
    if (data)
        [m addEntriesFromDictionary:data];
    [linkSession post:m];
}
- (void)syncLanguage:(Twin *)w {
    if (secureInput || [self preference:MWKeepLanguage] || ![self authorized:w] || w != armed)
        return;
    NSString *s = language();
    if (![s isEqual:@"-"] && ![applied isEqual:s]) {
        applied = s;
        [self transmit:w op:@"lang" data:@{@"lang" : s}];
    }
}
- (BOOL)command:(Twin *)w op:(NSString *)op data:(NSDictionary *)data {
    if ((secureInput && !MWPointerOperation(op)) || ![self authorized:w])
        return NO;
    if (![op isEqual:@"move"]) {
        armed = w;
        [self syncLanguage:w];
    }
    [self transmit:w op:op data:data];
    return YES;
}
- (void)focusWindow:(Twin *)w restore:(BOOL)restore {
    if (!w || w.session != self || !self.isSelected || lockDeadline)
        return;
    [self updateVisibility];
    if (w.desktop) {
        [desktopView updateDesktopMode];
        return;
    }
    if (secureInput || !syncWindows || !w.row || !connected || applying || !NSApp.active || w.changing || now() - live > 2 ||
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
        [self releaseKeys];
    if (restore)
        [desktopView beginDesktopRestore:w];
    [desktopView updateDesktopMode];
    armed = w;
    lastRequest = now();
    if (restore || ![w.row[@"id"] isEqual:front])
        [self transmit:w op:restore ? @"restore" : @"activate" data:nil];
    if ([self authorized:w] && !applying)
        [self syncLanguage:w];
    updateMenus();
}
- (void)raiseLocally:(Twin *)w {
    if (!w || !w.ready || w.miniaturized || [w.row[@"hidden"] boolValue] ||
        ([w.row[@"parent"] unsignedIntValue] && !w.parentWindow))
        return;
    w.indirect = YES;
    [w makeKeyAndOrderFront:nil];
    w.indirect = NO;
}
- (void)pickWindow:(Twin *)w {
    if (!w)
        return;
    BOOL restore = [w.row[@"mini"] boolValue] || [w.row[@"hidden"] boolValue];
    if (!restore)
        [self raiseLocally:w];
    [self focusWindow:w restore:restore];
}
- (void)updateDock {
    dock.peerName = MWDockName(self.displayName, endpoint.address);
    if (syncWindows && connected && !remoteLocked && ![self preference:MWHideRemoteApps])
        [dock update:[twins.allValues valueForKey:@"row"] front:front];
    else {
        pendingDockWindow = nil;
        [dock reset];
    }
}
- (void)completeDockSelection {
    Twin *w = pendingDockWindow;
    pendingDockWindow = nil;
    if (w && connected && !remoteLocked && (self.isSelected && NSApp.active) && now() < dockDeadline && now() - w.seen < 1.7 &&
        w.row && twins[w.row[@"id"]] == w && ![self preference:MWHideRemoteApps] && !isLocked())
        [self pickWindow:w];
}
// Retire local mirrors only. Discard bypasses remote close/minimize actions.
- (void)discardMirrors {
    pendingDockWindow = nil;
    [dock reset];
    applying = YES;
    if (!armed.desktop || !connected)
        [self releaseKeys];
    for (Twin *w in twins.allValues)
        [w discard];
    [twins removeAllObjects];
    applying = NO;
    remoteMenus = nil;
    lastFront = nil;
    updateMenus();
}
- (void)resetWindows {
    secureInput = canListen = hostSupportsSync = NO;
    laneEpoch = retiredVideo = retiredPreview = 0;
    [self discardMirrors];
    [desktopView resetDesktop];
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
- (void)pingSent:(double)t {
    heartbeat.sent = heartbeat.sent ? -1 : t;
}
- (void)pongReceived:(double)t {
    if (heartbeat.sent > 0 && t >= heartbeat.sent && t - heartbeat.sent < 1.3) {
        heartbeat.rtt = (t - heartbeat.sent) * 1000;
        heartbeat.sample = t;
    }
    heartbeat.sent = 0;
}
- (NSString *)roundTrip:(double)t {
    if (!heartbeat.sample || t - heartbeat.sample > 4)
        return nil;
    return [NSString stringWithFormat:@"%.1f ms", heartbeat.rtt];
}
- (Twin *)availableMirror {
    Twin *w = twins[front];
    if (w.ready && !w.miniaturized && ![w.row[@"hidden"] boolValue] &&
        (![w.row[@"parent"] unsignedIntValue] || w.parentWindow))
        return w;
    for (Twin *t in twins.allValues)
        if (t.ready && !t.miniaturized && ![t.row[@"hidden"] boolValue] && !MWTransient(t.row))
            return t;
    return nil;
}
- (MWHomeMode)homeMode {
    if (!endpoint)
        return MWNeedsEndpoint;
    if (remoteLocked)
        return canViewLogin ? MWCanViewLogin : MWLocked;
    if (waiting)
        return MWConnecting;
    if (!connected)
        return nextTry > 0 ? MWRetrying : MWDisconnected;
    if ([desktopView desktopTitle]) {
        if ([desktopView desktopPending])
            return MWDesktopStarting;
        return [desktopView desktopWindow] ? MWDesktopOpen : MWDesktopClosed;
    }
    if (!latestSeq)
        return MWDiscovering;
    if (!syncWindows)
        return MWNoDesktop;
    return [self availableMirror] ? MWMirrorsOnly : MWNoWindows;
}
- (void)displayStatus {
    if (!self.isSelected || !status)
        return;
    [library showRows];
    MWHomeMode mode = [self homeMode];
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
                    [desktopView desktopTitle] ? @"桌面 · " : @"", (unsigned long)twins.count, control];
        hint = [NSString stringWithFormat:@"%u 个窗口已就绪，%u 个全屏，%d 块扩展屏。可从「远程窗口」菜单切换。", ready, full, extra];
    }
    switch (mode) {
        case MWNeedsEndpoint:
            scope = @"—";
            hint = @"点「添加设备」查找附近的 Mac，或使用已配对的 SSH 地址。";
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
            scope = canPreviewLogin ? @"锁屏预览 · 只读" : @"已暂停共享";
            hint = canPreviewLogin ? @"双击预览或点「查看锁屏」打开登录窗口。解锁后自动恢复桌面。"
                 : canViewLogin ? @"可查看远程 Mac 的系统锁屏。解锁后将自动恢复连接。"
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
        case MWDesktopClosed: hint = @"连接仍在。双击设备或按 ⇧⌘D 打开桌面。"; break;
        case MWDesktopOpen:
            if (!syncWindows)
                hint = [self preference:MWLockWhenClosing] && supportsLock
                    ? @"关闭桌面保留连接。主动断开时将请求锁定远程 Mac。"
                    : @"双击设备返回桌面。关闭桌面会保留连接。";
            break;
    }
    if (connected && secureInput)
        hint = @"远端正在使用安全输入，键盘和输入法同步已暂停。鼠标仅可操作通过校验的普通窗口。";
    else if (connected && note.length)
        hint = note;
    else if (connected && !syncWindows && !hostSupportsSync)
        hint = @"当前只显示桌面。旧版 Host 仍可能传输独立窗口，请更新远端应用。";
    if (library.store.readOnly)
        hint = @"无法读取设备列表。已保留原文件，请检查权限和版本。";
    [status renderDevice:endpoint mode:mode state:state sharing:scope video:connected ? delivery : nil
                 latency:connected ? [self roundTrip:now()] : nil hint:hint ?: @""];
    Twin *window = desktopView.desktopWindow;
    if (!window)
        window = [self availableMirror];
    NSImage *image = nil;
    if (connected && window.ready && !isLocked() && [window.contentView isKindOfClass:NSImageView.class])
        image = [(NSImageView *)window.contentView image];
    [status renderPreview:image locked:remoteLocked || isLocked()];
}
- (void)showStatus {
    if (!self.isSelected)
        return;
    [self displayStatus];
    if (status.miniaturized)
        [status deminiaturize:nil];
    [status makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    updateMenus();
}
- (void)desktopDidClose {
    // Only a user close calls this path. Programmatic teardown clears the
    // desktop delegate before closing, including on lock and disconnect.
    Link *session = linkSession;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isSelected && connected && linkSession == session && ![desktopView desktopWindow] && !shuttingDown && !isLocked()) {
            if (NSApp.active)
                [self showStatus];
            else
                [status orderFront:nil];
        }
    });
}
- (void)stopViewing {
    if (self.isSelected)
        [status renderPreview:nil locked:remoteLocked || isLocked()];
    visibilityTicket = nil;
    [transfers stop];
    transfers = nil;
    sentBackground = supportsVisibility = supportsLock = NO;
    connectedAt = 0;
    if (activity) {
        [NSProcessInfo.processInfo endActivity:activity];
        activity = nil;
    }
    connected = NO;
    [self resetWindows];
    live = 0;
    lastFrame = 0;
}
- (void)disconnect {
    lockDeadline = 0;
    heartbeat = (Heartbeat){0};
    hostPermissions = nil;
    hostSupportsVideo = returnToDesktop = NO;
    [self retireLogin];
    unlockAccountMatches = foregroundConnect = NO;
    resumeBinding = nil;
    canViewLogin = canPreviewLogin = NO;
    waiting = NO;
    remoteLocked = NO;
    nextTry = 0;
    [linkSession close];
    linkSession = nil;
    [self stopViewing];
    lastBeat = 0;
}
- (void)start:(BOOL)explicitConnect {
    if (waiting || connected || shuttingDown || (explicitConnect && !self.isSelected))
        return;
    if (isLocked()) {
        state = @"本机已锁定";
        paused = YES;
        return;
    }
    paused = NO;
    if (explicitConnect && status && !status.visible && (self.isSelected && NSApp.active))
        [self showStatus];
    if (!endpoint) {
        state = @"连接另一台 Mac";
        [self showStatus];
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
    linkSession.delegate = self;
    linkSession.profile = self.profile;
    [linkSession openEndpoint:endpoint syncWindows:syncWindows];
    updateMenus();
    [self displayStatus];
}
- (void)launchConnection:(BOOL)direct {
    if (!endpoint || (device && ![[device.defaults objectForKey:MWManualLaunch] isEqual:@NO]) || (!direct && autoUnlock.enabled)) {
        state = @"等待主动连接";
        note = autoUnlock.enabled ? @"点「连接远程 Mac」后，才会在需要时使用钥匙串自动解锁。"
                                  : @"点「连接远程 Mac」开始连接。";
        [self displayStatus];
        return;
    }
    [self start:direct];
}
- (void)fail:(NSString *)message retry:(BOOL)retry {
    if (lockDeadline) {
        retry = NO;
        message = @"连接已断开，未确认远端锁定";
    }
    [self disconnect];
    state = message;
    if (retry && tries < 3 && !isLocked()) {
        int delay = 2 << tries++;
        nextTry = now() + delay;
    }
    if (!self.isSelected || isLocked() || shuttingDown)
        return;
    if (NSApp.active)
        [self showStatus];
    else {
        [self displayStatus];
        [status orderFront:nil];
    }
}
- (void)hintVisibleWindow {
    if (!self.isSelected || !NSApp.active || isLocked() || status.keyWindow || preferences.keyWindow || !started)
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
    if (key && (key != lastHintID || now() - lastHint > .38)) {
        [self transmit:second op:@"preheat" data:nil];
        lastHint = now();
    }
    lastHintID = key;
}
// Opening AppKit windows on an adjacent Space during a fullscreen transition
// can bring the desktop forward. Let the initial window set settle first.
- (void)position {
    if (!connected || applying || menuDepth)
        return;
    if (!self.isSelected || !NSApp.active) {
        if ([desktopView stageBackgroundDesktop])
            [self displayStatus];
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
    if ([desktopView desktopNeedsForeground]) {
        if (![desktopView desktopWindow].ready)
            return;
        if (!started && !ready && now() - [desktopView desktopWindow].seen < MIN(2., .32 + .16 * twins.count))
            return;
        started = YES;
        lastFront = front;
        coldUntil = now() + 1.1;
        [desktopView showDesktop];
        return;
    }
    if (status.keyWindow && (started || [desktopView desktopTitle]))
        return;
    if ([desktopView desktopLive] || [desktopView desktopSpaceActive])
        lastFront = front;
    [desktopView finishDesktopRestore:w];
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
        [self raiseLocally:w];
        applying = NO;
        lastFront = w.row[@"id"];
    } else if (started && w.ready && ![front isEqual:lastFront] && !status.keyWindow && now() - lastRequest > .32) {
        lastFront = front;
        [self raiseLocally:w];
    }
    if (![desktopView desktopLive] && ![desktopView desktopSpaceActive] && (ready || now() > coldUntil)) {
        for (Twin *t in twins.allValues)
            if (t != w)
                [t alignFullscreen];
        [w alignFullscreen];
    }
    if (dirty)
        [self menus];
    if (armed)
        [self syncLanguage:armed];
}
@end
