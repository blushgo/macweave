#import "Windows.h"
#import "Pointer.h"
#import "Candidates.h"
#import "Language.h"
#import "ConnectionPanel.h"
#import "SettingsWindow.h"
#import "Preferences.h"
#import "Transfer.h"
#import "DesktopView.h"
#import "Dock.h"
#import "DockPipe.h"
#import "TransferUI.h"
#import "AudioPlayer.h"
#import "LoginWindow.h"
#import "LoginPreview.h"
#import "AutoUnlock.h"
#import "UnlockPanel.h"
#import <Carbon/Carbon.h>

#import "Devices.h"
#import "DeviceEditor.h"
#import "Discovery.h"

@class Controller, MWLibrary;
// The application owns navigation. Only Controller owns a peer's state and network I/O.
static Controller *controller;
static MWLibrary *library;
static MWConnectionPanel *status;
static MWSettingsWindow *preferences;
static BOOL dirty, shuttingDown;
static int menuDepth;
typedef struct { double sent, sample, rtt; } Heartbeat;

@interface MWLibrary : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate>
@property(strong) MWDeviceStore *store;
@property(strong) NSMutableDictionary<NSString *, Controller *> *sessions;
@property(strong) NSStatusItem *indicator;
- (void)showRows;
- (void)act:(NSString *)action identifier:(NSString *)identifier;
- (void)fillDevices:(NSMenu *)menu;
@end

void updateMenus(void) { dirty = YES; }

@interface Controller : NSObject <NSWindowDelegate, LinkEvents, MWWindowSession> {
    @public
    NSMutableDictionary<NSNumber *, Twin *> *twins;
    NSNumber *front, *lastFront;
    NSArray *remoteMenus;
    NSDictionary *video, *desktopFocus;
    BOOL syncWindows, hostSupportsSync, secureInput;
    Link *linkSession;
    double live, lastBeat, lastFrame, nextTry, sampleTime, lastRequest;
    int delivered, tries, extra, latestSeq;
    BOOL waiting, connected, started, paused, applying;
    BOOL remoteLocked;
    BOOL canViewLogin, canPreviewLogin;
    MWLoginPreview *loginPreview;
    MWLoginWindow *loginWindow;
    MWAutoUnlock *autoUnlock;
    BOOL unlockAccountMatches, foregroundConnect;
    NSString *resumeBinding;
    double resumeDeadline;
    NSString *state, *applied, *delivery, *note;
    __weak Twin *armed;
    NSDictionary *hostPermissions;
    BOOL hostSupportsVideo, returnToDesktop;
    MWEndpoint *endpoint;
    unsigned laneEpoch;
    id activity;
    MWDock *dock;
    __weak Twin *pendingDockWindow;
    double dockDeadline;
    BOOL canListen;
    NSString *audioToken;
    MWAudioPlayer *audioPlayer;
    __weak Twin *audioWindow;

    Heartbeat heartbeat;
    double coldUntil, ping, lastHint, connectedAt, lockDeadline, visibilityDeadline;
    uint32_t lastHintID, retiredVideo, retiredPreview;
    BOOL supportsVisibility, sentBackground, supportsLock;
    MWDevice *device;
    MWDesktopView *desktopView;
    MWTransferUI *transfers;
    NSString *visibilityTicket;
}
- (void)setup:(MWDevice *)entry;
- (void)displayStatus;
- (void)tick;
- (void)menus;
- (void)disconnect;
- (void)updateVisibility;
- (void)connect:(id)sender;
- (void)stop:(id)sender;
- (void)status:(id)sender;
- (void)showSettings:(id)sender;
- (void)toggleWindowSync:(id)sender;
- (void)viewLogin:(id)sender;
@end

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
- (BOOL)previewInFront {
    return self.isSelected && !shuttingDown && remoteLocked && canPreviewLogin && linkSession &&
           NSApp.active && status.keyWindow && status.visible && !status.miniaturized &&
           (status.occlusionState & NSWindowOcclusionStateVisible) && !isLocked();
}
- (void)endLoginPreview {
    [loginPreview stop];
    loginPreview = nil;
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
- (BOOL)presentLogin {
    if (!self.isSelected || !remoteLocked || !canViewLogin || !linkSession || shuttingDown || isLocked())
        return NO;
    [self endLoginPreview];
    if (!loginWindow) {
        loginWindow = [[MWLoginWindow alloc] initWithLink:linkSession target:self];
        if (!loginWindow)
            return NO;
        if (device)
            [(NSWindow *)(id)loginWindow setTitle:[self.displayName stringByAppendingString:@" · 远程 Mac 锁屏"]];
        loginWindow.delegate = self;
    }
    [loginWindow makeKeyAndOrderFront:nil];
    [status orderOut:nil];
    return YES;
}
- (void)awaitUnlock:(NSDictionary *)packet initial:(BOOL)initial {
    remoteLocked = YES;
    canViewLogin = [packet[@"loginView"] isEqual:@YES] && [packet[@"loginVideo"] isEqual:@YES];
    canPreviewLogin = canViewLogin && [packet[@"loginPreview"] isEqual:@YES];
    waiting = YES;
    tries = 0;
    state = @"远程 Mac 已锁屏";
    [linkSession pauseInput];
    [self stopViewing];
    if (!self.isSelected)
        return;
    // Do not wake the remote display or take focus behind another application.
    [preferences orderOut:nil];
    // Keep a focused list in place unless an explicit connection qualifies
    // for the original one-shot unlock in the interactive viewer.
    BOOL offer = initial && NSApp.active && canViewLogin && unlockAccountMatches &&
                 [autoUnlock matches:linkSession.unlockBinding];
    if (NSApp.active && (offer || !canPreviewLogin || !status.keyWindow) && [self presentLogin]) {
        if (offer)
            [loginWindow prepareAutoUnlock:autoUnlock];
        return;
    }
    [self displayStatus];
    if (NSApp.active)
        [status makeKeyAndOrderFront:nil];
    else
        [status orderFront:nil];
}
- (void)retireLogin {
    [self endLoginPreview];
    loginWindow.delegate = nil;
    [loginWindow close];
    loginWindow = nil;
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
- (void)listing:(NSDictionary *)msg {
    live = now();
    BOOL pausedKeys = [msg[@"secureInput"] isEqual:@YES];
    if (secureInput != pausedKeys) {
        secureInput = pausedKeys;
        applied = nil;
        remoteMenus = nil;
        if (self.isSelected)
            hideCandidates();
        [desktopView.desktopWindow updateInputNotice];
        updateMenus();
    }
    BOOL hadDesktop = [desktopView desktopWindow] != nil;
    [desktopView desktopList:msg[@"desktop"] session:linkSession user:self.displayName];
    if (self.isSelected && hadDesktop && ![desktopView desktopTitle] && !syncWindows && !status.visible && !preferences.visible)
        [status orderFront:nil];
    latestSeq = [msg[@"seq"] intValue];
    applying = YES;
    NSNumber *selected = msg[@"front"];
    if (![front isEqual:selected]) {
        if (self.isSelected)
            hideCandidates();
        front = selected;
        remoteMenus = nil;
        updateMenus();
        if (armed.desktop)
            applied = nil;
        else if (armed && ![armed.row[@"id"] isEqual:selected] && now() - lastRequest > .65)
            [self releaseKeys];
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
    desktopFocus = !secureInput && front && pid.intValue > 1 ? @{@"id":front, @"pid":pid} : nil;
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
            w.session = self;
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
    [self updateDock];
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
- (void)editUnlock:(id)sender {
    if (!self.isSelected || !endpoint || isLocked())
        return;
    Link *original = linkSession;
    MWEditAutoUnlock(autoUnlock, endpoint, ^NSString *{
        return original == linkSession && unlockAccountMatches && (connected || remoteLocked)
            ? original.unlockBinding : nil;
    });
    updateMenus();
}
- (void)settings:(id)sender {
    if (!self.isSelected || connected || waiting || nextTry > 0 || isLocked())
        return;
    [self status:nil];
    [library act:device ? @"edit" : @"add" identifier:device.identifier];
}
- (void)viewLogin:(id)sender {
    [self presentLogin];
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
- (void)linkFailed:(NSString *)message {
    [self fail:message retry:YES];
}
- (void)receive:(NSDictionary *)m {
    NSString *event = m[@"event"];
    if (lockDeadline && ([event isEqual:@"lockResult"] || [event isEqual:@"locked"])) {
        BOOL locked = [event isEqual:@"locked"] || [m[@"locked"] isEqual:@YES];
        [self disconnect];
        state = locked ? @"远端已锁定并断开" : @"已断开，未确认远端锁定";
        [self showStatus];
        return;
    }
    if ([event isEqual:@"hostStopped"]) {
        [self fail:@"远程 Mac 已断开连接" retry:NO];
        return;
    }
    if (remoteLocked) {
        if ([event isEqual:@"loginPreview"]) {
            [loginPreview receive:m];
            return;
        }
        if (self.isSelected)
            [loginWindow receiveLogin:m];
        if ([event isEqual:@"pong"])
            lastBeat = now();
        if ([event isEqual:@"unlocked"]) {
            // Retire the old decoder and input queue. The new host instance
            // rechecks permissions, session ownership and the screen lock.
            NSString *binding = loginWindow.autoUnlockConfirmed ? linkSession.unlockBinding : nil;
            [self disconnect];
            resumeBinding = binding;
            resumeDeadline = now() + 5;
            state = @"远程 Mac 已解锁，正在恢复窗口…";
            nextTry = now() + .65;
            [self displayStatus];
            if (self.isSelected && status && !status.visible)
                [status orderFront:nil];
        }
        return;
    }
    lastBeat = now();
    if (waiting && [event isEqual:@"hello"]) {
        if ([m[@"v"] intValue] != MWProtocolVersion) {
            [self fail:@"请更新两端应用" retry:NO];
            return;
        }
        if ([m[@"busy"] boolValue]) {
            [self fail:@"远程 Mac 已有其他连接" retry:YES];
            return;
        }
        if (![m[@"ax"] boolValue] || ![m[@"sc"] boolValue]) {
            [self fail:[m[@"locked"] boolValue] ? @"请先在远端解锁，再检查录屏和辅助功能授权"
                                          : @"请在远端检查录屏和辅助功能授权" retry:NO];
            return;
        }
        hostSupportsVideo = [m[@"videoSettings"] isEqual:@YES];
        hostPermissions = hostSupportsVideo ? @{
            @"desktop":@([m[@"shareDesktop"] isEqual:@YES]), @"login":@([m[@"loginVideo"] isEqual:@YES]),
            @"audio":@([m[@"allowAudio"] isEqual:@YES])
        } : nil;
        unlockAccountMatches = [endpoint.user isEqual:m[@"unlockAccount"]];
        BOOL handoff = [resumeBinding isEqual:linkSession.unlockBinding] && unlockAccountMatches &&
                       now() < resumeDeadline && (self.isSelected && NSApp.active) && !isLocked();
        resumeBinding = nil;
        BOOL initial = foregroundConnect;
        foregroundConnect = NO;
        if ([m[@"locked"] boolValue]) {
            if ([m[@"holding"] isEqual:@YES])
                [self awaitUnlock:m initial:initial];
            else
                [self fail:@"请先解锁远程 Mac 或更新 MacWeave Host" retry:NO];
            return;
        }
        tries = 0;
        waiting = NO;
        connected = YES;
        hostSupportsSync = [m[@"windowSync"] isEqual:@YES];
        if (handoff)
            [linkSession post:@{@"op":@"unlockHandoff"}];
        transfers = [MWTransferUI new];
        transfers.link = linkSession;
        transfers.peer = [self peer];
        transfers.selected = self.isSelected;
        if (MWUnsigned(m[@"transfer"], MWTransferText | MWTransferFiles))
            transfers.available = [m[@"transfer"] unsignedIntegerValue];
        connectedAt = now();
        supportsVisibility = [m[@"visibility"] isEqual:@YES];
        supportsLock = [m[@"lockOnExit"] isEqual:@YES];
        [self updateVisibility];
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
        [self pongReceived:lastBeat];
        return;
    }
    if ([event isEqual:@"locked"]) {
        [self awaitUnlock:m initial:NO];
        return;
    }
    if ([event isEqual:@"visibility"]) {
        if ([visibilityTicket isEqual:m[@"token"]]) {
            retiredPreview = latestSeq;
            visibilityTicket = nil;
        }
        return;
    }
    if ([event isEqual:@"audioStopped"] && [audioToken isEqual:m[@"token"]]) {
        [self stopAudio];
        return;
    }
    if ([event isEqual:@"appAudio"]) {
        if ([audioToken isEqual:m[@"token"]] && [front isEqual:m[@"id"]] && audioWindow == twins[front] &&
            [self authorized:audioWindow])
            [audioPlayer play:m[@"pcm"]];
        return;
    }
    if ([event isEqual:@"transfer"]) {
        [transfers receive:m];
        return;
    }
    if ([event isEqual:@"error"]) {
        [self fail:@"远端窗口采集失败" retry:YES];
        return;
    }
    if (!secureInput && self.isSelected && syncWindows && [event isEqual:@"candidates"] && connected && [m[@"id"] isEqual:front] && armed == twins[front])
        showCandidates(armed, m);
    if (syncWindows && [event isEqual:@"dockIcon"] && ![self preference:MWHideRemoteApps] && !isLocked()) {
        [dock receiveIcon:m];
        return;
    }
    if ([event isEqual:@"list"])
        [self listing:m];
    if (!secureInput && [event isEqual:@"menus"] && [front isEqual:m[@"id"]] && [twins[front].row[@"pid"] isEqual:m[@"pid"]]) {
        remoteMenus = m[@"items"];
        updateMenus();
    }
    if ([event isEqual:@"fallback"])
        note = @"视频编码暂不可用，正在更新预览。";
    if (!secureInput && [event isEqual:@"ack"] && ![m[@"result"] isEqual:@"ok"] && ![m[@"result"] isEqual:@"performed"] &&
        ![m[@"op"] isEqual:@"up"])
        note = @"上次操作未通过，请重新选中目标窗口。";
}
- (void)preview:(NSData *)data header:(MWHeader)h {
    if (h.wid == MWDesktopID) {
        if (connected && !isLocked())
            [desktopView desktopPreview:data token:h.epoch];
        return;
    }
    Twin *w = twins[@(h.wid)];
    if (visibilityTicket || !connected || !w || h.epoch <= retiredPreview || h.epoch < w.birth || isLocked())
        return;
    if (w.epoch && [video[@"id"] isEqual:@(h.wid)] && now() - lastFrame < 1.8)
        return;
    [w still:data];
}
- (void)present:(CMSampleBufferRef)s header:(MWHeader)h {
    if (h.kind == MWLoginVideo) {
        if (loginPreview && [self previewInFront])
            [loginPreview present:s header:h];
        else if (self.isSelected && remoteLocked && canViewLogin && !shuttingDown && h.wid == MWLoginID)
            [loginWindow present:s epoch:h.epoch sequence:h.sequence];
        return;
    }
    if (remoteLocked || h.kind != MWVideo || isLocked() || sentBackground || visibilityTicket)
        return;
    Twin *w = h.wid == MWDesktopID ? [desktopView desktopWindow] : twins[@(h.wid)];
    if (h.wid == MWDesktopID && (![desktopView desktopLive] || isLocked()))
        return;
    if (!w || w.epoch > h.epoch || !connected)
        return;
    if (h.epoch < laneEpoch || h.epoch <= retiredVideo)
        return;
    if (laneEpoch != h.epoch) {
        delivered = 0;
        sampleTime = now();
    }
    w.epoch = h.epoch;
    laneEpoch = h.epoch;
    [w presentSample:s];
    if (w.currentFrame) {
        delivered++;
        lastFrame = now();
    }
}
@end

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

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        library = [MWLibrary new];
        NSApp.delegate = library;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
        return 0;
    }
}
