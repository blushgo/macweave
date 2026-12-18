// Messages, previews and video arriving from the host over the SSH link.
#import "Controller.h"
#import "Library.h"
#import "CandidateStrip.h"
#import "SettingsWindow.h"
#import "Preferences.h"
#import "Transfer.h"


@implementation Controller (Messages)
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
