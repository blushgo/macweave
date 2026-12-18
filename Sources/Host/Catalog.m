#import "Catalog.h"
#import "VideoProfile.h"
#import "Candidates.h"
#import "DesktopSource.h"
#import "Access.h"
#import "Input.h"
#import "Menu.h"
#import "Displays.h"
#import "Outbox.h"
#import "WindowDiscovery.h"
#import "Capture.h"
#import "PreviewPolicy.h"
#import "DockIcon.h"
#import <dlfcn.h>

// AXWindows can omit every window on other Spaces. Query membership without
// changing the active Space. No undocumented symbols are required at link time.
static NSArray *spacesFor(NSNumber *window) {
    static unsigned (*connection)(void);
    static CFArrayRef (*managed)(unsigned);
    static CFArrayRef (*members)(unsigned, int, CFArrayRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (!h)
            return;
        connection = dlsym(h, "SLSMainConnectionID");
        managed = dlsym(h, "SLSCopyManagedDisplaySpaces");
        members = dlsym(h, "CGSCopySpacesForWindows");
        if (!members)
            members = dlsym(h, "SLSCopySpacesForWindows");
    });
    if (!connection || !managed || !members)
        return @[];
    CFArrayRef a = window ? members(connection(), 7, (__bridge CFArrayRef) @[ window ]) : managed(connection());
    return CFBridgingRelease(a) ?: @[];
}
static SCDisplay *screenFor(CGRect r, NSArray *displays) {
    SCDisplay *best = nil;
    CGFloat area = 0;
    for (SCDisplay *s in displays) {
        CGRect match = CGRectIntersection(r, s.frame);
        CGFloat weight = match.size.width * match.size.height;
        if (!best || weight > area) {
            best = s;
            area = weight;
        }
    }
    return best;
}
// The main queue owns mode changes. The SSH writer also checks the mode
// before sending any queued per-window video or preview.
static atomic_bool syncing;
static BOOL background;
BOOL syncingWindows(void) {
    return syncing;
}
static NSDictionary *catalog(SCShareableContent *c, BOOL mirrors) {
    pid_t current = active();
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableDictionary *map = [NSMutableDictionary dictionary], *owners = [NSMutableDictionary dictionary],
                        *refs = [NSMutableDictionary dictionary];
    NSMutableOrderedSet *ids = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary *parents = [NSMutableDictionary dictionary], *kinds = [NSMutableDictionary dictionary];
    for (SCWindow *w in c.windows) {
        pid_t p = w.owningApplication.processID;
        if ((!mirrors && (!MWDesktopAllowed || p != current || !w.isOnScreen)) ||
            p <= 1 || p == getpid() || w.windowID == MWDesktopID || !goodRect(w.frame))
            continue;
        NSRunningApplication *a = owners[@(p)] ?: [NSRunningApplication runningApplicationWithProcessIdentifier:p];
        if (!eligible(a))
            continue;
        owners[@(p)] = a;
        map[@(w.windowID)] = w;
        [ids addObject:@(w.windowID)];
    }
    unsigned focus = 0;
    for (NSRunningApplication *a in owners.allValues) {
        pid_t p = a.processIdentifier;
        id app = appRef(p);
        if (current == p && (mirrors || !IsSecureEventInputEnabled()))
            focus = wid(focusedWindow(app, p));
        collectAXWindows(p, a.hidden, app, map, ids, refs, parents, kinds);
    }
    NSMutableSet *visibleSpaces = [NSMutableSet set], *fullSpaces = [NSMutableSet set];
    for (NSDictionary *d in mirrors ? spacesFor(nil) : @[]) {
        NSDictionary *current = d[@"Current Space"];
        NSNumber *selected = current[@"id64"] ?: current[@"ManagedSpaceID"];
        if (selected)
            [visibleSpaces addObject:selected];
        for (NSDictionary *s in d[@"Spaces"]) {
            NSNumber *key = s[@"id64"] ?: s[@"ManagedSpaceID"];
            if (key && [s[@"type"] intValue] == 4)
                [fullSpaces addObject:key];
        }
    }
    unsigned front = 0;
    for (NSNumber *k in ids) {
        if (!mirrors && k.unsignedIntValue != focus)
            continue;
        SCWindow *w = map[k];
        id ax = refs[k];
        pid_t p = w.owningApplication.processID;
        if (!w && ax)
            AXUIElementGetPid((__bridge AXUIElementRef)ax, &p);
        NSRunningApplication *a = owners[@(p)];
        if (!a)
            continue;
        BOOL remoteSpace = NO, fullSpace = NO;
        if (mirrors && w && (!w.isOnScreen || !ax)) {
            for (NSNumber *s in spacesFor(k)) {
                if ([fullSpaces containsObject:s])
                    fullSpace = YES;
                if (visibleSpaces.count && ![visibleSpaces containsObject:s])
                    remoteSpace = YES;
            }
        }
        if (!ax && (a.activationPolicy != NSApplicationActivationPolicyRegular || w.windowLayer != 0 ||
                    (!w.isOnScreen && !remoteSpace) || w.frame.size.width < 80 || w.frame.size.height < 60))
            continue;
        // Suppress auxiliary off-space WindowServer surfaces, keep AX-backed Spaces.
        NSString *kind = kinds[k];
        if (w && !w.isOnScreen && (kind.length || [av(ax, @"AXSubrole") isEqual:@"AXFloatingWindow"]))
            continue;
        if (!MWCanControlTransient(kind, p, k.unsignedIntValue, current, focus))
            [refs removeObjectForKey:k];
        CGRect r = w ? w.frame : box(ax);
        if (!goodRect(r) || (!parents[k] && (r.size.width < 50 || r.size.height < 32)))
            continue;
        SCDisplay *d = screenFor(r, c.displays);
        if (!d)
            continue;
        BOOL full = [av(ax, @"AXFullScreen") boolValue], mini = [av(ax, @"AXMinimized") boolValue];
        if (fullSpace && r.size.width >= d.frame.size.width * .94 && r.size.height >= d.frame.size.height * .9)
            full = YES;
        if (kind.length)
            full = NO;
        if (refs[k] && p == current && k.unsignedIntValue == focus && !mini && !a.hidden)
            front = focus;
        if (!mirrors) {
            // Desktop key events still require the exact window and process.
            // Never read the title, traffic lights or menus just for this.
            if (front)
                [rows addObject:@{@"id":k, @"pid":@(p), @"display":@(d.displayID), @"ax":@YES}];
            continue;
        }
        NSString *name = a.localizedName ?: @"远程应用";
        NSString *title = w.title ?: av(ax, @"AXTitle");
        if (![title isKindOfClass:NSString.class] || !title.length)
            title = name;
        if (title.length > 220)
            title = [title substringToIndex:220];
        [rows addObject:@{
            @"id" : k,
            @"pid" : @(p),
            @"app" : name,
            @"bundle" : a.bundleIdentifier ?: @"",
            @"title" : title,
            @"display" : @(d.displayID),
            @"rect" : shape(CGRectOffset(r, -d.frame.origin.x, -d.frame.origin.y)),
            @"full" : @(full),
            @"mini" : @(mini),
            @"hidden" : @(a.hidden),
            @"ax" : @(refs[k] != nil),
            @"kind" : kind ?: @"",
            @"otherSpace" : @(remoteSpace && !kind.length),
            @"lights" : ax && !full && !kind.length ? lights(ax) : @{},
            @"parent" : parents[k] ?: @0
        }];
    }
    return @{@"rows" : rows, @"front" : @(front), @"windows" : map, @"refs" : refs, @"content" : c};
}
static BOOL scanning, reading;
static NSDictionary<NSNumber *, SCWindow *> *windows;
static NSDictionary *refs, *byID;
static NSArray *previews;
static uint32_t sequence;
static unsigned previewIndex;
static NSMutableDictionary<NSNumber *, NSNumber *> *refreshed;
static NSNumber *currentID;
static NSNumber *warmID, *warmPID, *previousID;
static double warmUntil, busyUntil;
static unsigned observedDrops;
static VideoLane *lane;
static NSNumber *audioID, *audioPID;
static void stopAudio(void) {
    if (!lane.audioToken)
        return;
    [lane stop];
    notifyClient(@{@"event" : @"audioStopped", @"token" : lane.audioToken});
    lane.audioToken = nil;
    audioID = audioPID = nil;
}
static MWDesktopSource *desktop;
static double lastMenu;
static NSArray *previous;
static int errors;
void endCatalog(void) {
    [lane stop];
    lane = nil;
    desktop = nil;
}
static void update(NSDictionary *result) {
    if (!lane || isLocked())
        return;
    if (!result) {
        if (++errors == 4)
            notifyClient(@{@"event" : @"error", @"code" : @"catalog"});
        return;
    }
    errors = 0;
    windows = result[@"windows"];
    refs = result[@"refs"];
    BOOL secure = IsSecureEventInputEnabled();
    NSNumber *f = result[@"front"];
    if (secure) {
        previous = nil;
        lastMenu = 0;
        releaseHeldKeys();
        stopCandidates();
        // A live mirror still needs a video target, never a keyboard grant.
        if (!syncing || ![av(refs[f], @"AXSubrole") isEqual:@"AXStandardWindow"])
            f = @0;
    }
    NSArray *rows = result[@"rows"];
    NSMutableDictionary *indexed = [NSMutableDictionary dictionary];
    NSMutableArray *keys = [NSMutableArray array];
    for (NSDictionary *r in rows) {
        NSNumber *k = r[@"id"];
        indexed[k] = r;
        if (syncing && ![r[@"mini"] boolValue] && ![r[@"hidden"] boolValue] && windows[k])
            [keys addObject:k];
    }
    byID = indexed;
    if (![currentID isEqual:f]) {
        // A focus change can precede key-up, even within the same process.
        // Release keys to their original owners without cancelling the drag.
        releaseHeldKeys();
        previousID = currentID;
        currentID = f;
        previous = nil;
        lastMenu = 0;
    }
    if (![keys containsObject:f])
        f = keys.firstObject ?: @0;
    if (lane.audioToken && (![audioID isEqual:f] || ![audioID isEqual:currentID] ||
                            ![audioPID isEqual:byID[f][@"pid"]] || ![byID[f][@"ax"] boolValue] ||
                            windows[f].owningApplication.processID != audioPID.intValue ||
                            !targetFocused(audioPID.intValue, f.unsignedIntValue)))
        stopAudio();
    [desktop update:result[@"content"] lane:lane];
    if (!background && syncing && desktop.mode != MWViewLive)
        [lane follow:windows[f] scale:2];
    NSDictionary *stats = lane.stats;
    unsigned drops = [stats[@"dropped"] unsignedIntValue];
    if (drops > observedDrops)
        busyUntil = now() + .8;
    observedDrops = drops;
    if ([stats[@"id"] isEqual:f] && [stats[@"encoded"] unsignedIntValue] > 0 &&
        (sequence % 10 || [stats[@"encoded"] unsignedIntValue] > 1))
        [keys removeObject:f];
    if (!refreshed)
        refreshed = [NSMutableDictionary dictionary];
    for (NSNumber *key in refreshed.allKeys)
        if (!indexed[key])
            [refreshed removeObjectForKey:key];
    previews = keys;
    notifyClient(@{
        @"event" : @"list",
        @"seq" : @(++sequence),
        @"syncWindows" : @(syncingWindows()),
        @"rows" : syncing ? rows : @[],
        @"secureInput" : @(secure),
        @"focusPID" : secure ? @0 : (indexed[currentID][@"pid"] ?: @0),
        @"front" : currentID,
        @"video" : stats,
        @"desktop" : desktop.info,
        @"extra" : @(extraDisplays())
    });
    pid_t p = [indexed[currentID][@"pid"] intValue];
    if (!secure && !background && syncing && p > 1 && !reading && now() - lastMenu > 1) {
        lastMenu = now();
        reading = YES;
        NSNumber *who = currentID;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSArray *tree = menuTreeFor(p);
            dispatch_async(dispatch_get_main_queue(), ^{
                reading = NO;
                if (!lane || !syncing || isLocked() || IsSecureEventInputEnabled() || ![currentID isEqual:who] || [previous isEqual:tree])
                    return;
                previous = tree;
                notifyClient(@{@"event" : @"menus", @"id" : who, @"pid" : @(p), @"items" : tree});
            });
        });
    }
}
static void scan(void) {
    if (scanning || !lane || isLocked())
        return;
    scanning = YES;
    BOOL mirrors = syncing;
    // Both modes need the same set of protected processes for the desktop
    // filter. Limit the window scan inside catalog() without resetting the display.
    [SCShareableContent
        getShareableContentExcludingDesktopWindows:YES
                               onScreenWindowsOnly:NO
                                 completionHandler:^(SCShareableContent *c, NSError *e) {
                                     dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                                         NSDictionary *state = c && !e && !isLocked() ? catalog(c, mirrors) : nil;
                                         dispatch_async(dispatch_get_main_queue(), ^{
                                             scanning = NO;
                                             if (mirrors == syncing)
                                                 update(state);
                                             else
                                                 scan();
                                         });
                                     });
                                 }];
}
void startCatalog(BOOL syncWindows, NSDictionary *profile) {
    background = NO;
    syncing = syncWindows;
    lane = [VideoLane new];
    lane.profile = MWValidVideoProfile(profile) ? profile : MWDefaultVideoProfile();
    desktop = [MWDesktopSource new];
    scan();
    repeat(.38, ^{
        scan();
    });
    repeat(.12, ^{
        if (!lane || !syncing || !previews.count || isLocked())
            return;
        if (congested()) {
            busyUntil = now() + .8;
            return;
        }
        BOOL busy = now() < busyUntil;
        if (warmID && now() < warmUntil && !busy && [previews containsObject:warmID] &&
            [byID[warmID][@"pid"] isEqual:warmPID] && ![warmID isEqual:lane.stats[@"id"]]) {
            BOOL full = [byID[warmID][@"full"] boolValue];
            if (now() - [refreshed[warmID] doubleValue] >= MWPreviewPeriod(NO, full, YES, 0) &&
                sendPreview(windows[warmID], sequence, full || [warmID isEqual:previousID])) {
                refreshed[warmID] = @(now());
                return;
            }
        }
        // Cold previews still get time between updates of the visible surface.
        for (unsigned n = 0; n < previews.count; n++) {
            NSNumber *key = previews[previewIndex++ % previews.count];
            BOOL full = [byID[key][@"full"] boolValue];
            double age = MWPreviewPeriod(busy, full, NO, (unsigned)previews.count);
            if (refreshed[key] && now() - [refreshed[key] doubleValue] < age)
                continue;
            SCWindow *w = windows[key];
            if (w && sendPreview(w, sequence, full || [key isEqual:previousID]))
                refreshed[key] = @(now());
            break;
        }
    });
    repeat(1, ^{
        if (lane && !isLocked())
            displayMaintenance();
    });
}
void request(NSDictionary *d) {
    NSString *t = d[@"op"];
    if (!lane || ![t isKindOfClass:NSString.class])
        return;
    if ([t isEqual:@"visibility"]) {
        NSNumber *value = d[@"background"];
        if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() ||
            background == value.boolValue)
            return;
        background = value.boolValue;
        if (background) {
            releaseInput();
            stopAudio();
            [desktop demote];
            [lane stop];
            warmID = warmPID = nil;
        }
        scan();
        return;
    }
    if ([t isEqual:@"videoProfile"]) {
        NSDictionary *profile = d[@"profile"];
        if (MWValidVideoProfile(profile) && ![lane.profile isEqual:profile]) {
            lane.profile = profile;
            scan();
        }
        return;
    }
    if ([t isEqual:@"syncWindows"]) {
        id enabled = d[@"enabled"];
        if (![enabled isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)enabled) != CFBooleanGetTypeID() ||
            [enabled boolValue] == syncing)
            return;
        syncing = [enabled boolValue];
        if (!syncing) {
            stopAudio();
            if (desktop.mode != MWViewLive) {
                [lane stop];
                releaseInput();
            } else {
                stopCandidates();
            }
            previews = previous = nil;
            refreshed = nil;
            warmID = warmPID = previousID = nil;
            lastMenu = 0;
        }
        scan();
        return;
    }
    if ([t isEqual:@"idr"]) {
        [lane keyframe];
        return;
    }
    if ([t isEqual:@"release"]) {
        stopAudio();
        releaseInput();
        return;
    }
    if ([t isEqual:@"mute"]) {
        stopAudio();
        scan();
        return;
    }
    if ([t isEqual:@"view"]) {
        if (background && [d[@"mode"] isEqual:@(MWViewLive)])
            return;
        if ([d[@"mode"] isEqual:@(MWViewLive)])
            stopAudio();
        [desktop select:d lane:lane];
        scan();
        return;
    }
    if (background && ![t isEqual:@"dockIcon"])
        return;
    if ([t isEqual:@"desktopInput"]) {
        [desktop input:d focused:currentID row:byID[currentID] window:refs[currentID]];
        return;
    }
    if (!syncing)
        return;
    if ([t isEqual:@"dockIcon"]) {
        NSNumber *key = d[@"id"];
        if ([key isKindOfClass:NSNumber.class] && !congested()) {
            NSDictionary *packet = MWDockIconReply(byID[key], d);
            if (packet)
                notifyClient(packet);
        }
        return;
    }
    if ([t isEqual:@"preheat"]) {
        NSNumber *key = d[@"id"];
        if ([key isKindOfClass:NSNumber.class] && [byID[key][@"pid"] isEqual:d[@"pid"]] &&
            [previews containsObject:key]) {
            warmID = key;
            warmPID = d[@"pid"];
            warmUntil = now() + .85;
        }
        return;
    }
    if (desktop.mode == MWViewLive)
        return;
    NSNumber *k = d[@"id"];
    if (![k isKindOfClass:NSNumber.class])
        return;
    NSDictionary *r = byID[k];
    if (!r || ![d[@"pid"] isEqual:r[@"pid"]])
        return;
    if ([t isEqual:@"appAudio"]) {
        NSString *token = d[@"token"];
        if (![token isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:token])
            return;
        stopAudio();
        if (!MWAudioAllowed || ![k isEqual:currentID] || ![r[@"ax"] boolValue] ||
            [r[@"parent"] unsignedIntValue] || [r[@"kind"] length] || !refs[k] ||
            !targetFocused([r[@"pid"] intValue], k.unsignedIntValue)) {
            notifyClient(@{@"event" : @"audioStopped", @"token" : token});
            return;
        }
        [lane stop];
        lane.audioToken = token;
        audioID = k;
        audioPID = r[@"pid"];
        scan();
        return;
    }
    NSString *status = @"invalid";
    @try {
        if (MWTransient(r) && (!refs[k] || [t isEqual:@"activate"] || [t isEqual:@"restore"] ||
                               [t isEqual:@"place"] || [t isEqual:@"full"] || [t isEqual:@"button"])) {
            status = @"modal";
        } else if (!refs[k] && [r[@"otherSpace"] boolValue] && [t isEqual:@"activate"]) {
            NSRunningApplication *app =
                [NSRunningApplication runningApplicationWithProcessIdentifier:[r[@"pid"] intValue]];
            if (eligible(app) && !isLocked() && !IsSecureEventInputEnabled()) {
                releaseInput();
                [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                // Activation alone never authorizes input. Require the exact AX id on the next scan.
                status = @"ok";
            }
        } else
            status = operate(d, refs[k]);
    } @catch (NSException *ex) {
        status = @"invalid";
    }
    if (![status isEqual:@"ok"] || [t isEqual:@"activate"] || [t isEqual:@"restore"] || [t isEqual:@"lang"] ||
        [t isEqual:@"button"] || [t isEqual:@"menu"] || [t isEqual:@"full"] || [t isEqual:@"place"]) {
        if (![t isEqual:@"move"] && ![t isEqual:@"drag"])
            notifyClient(@{@"event" : @"ack", @"id" : k, @"op" : t, @"result" : status});
        if ([status isEqual:@"ok"] && ![t isEqual:@"lang"]) {
            lastMenu = 0;
            later(.1, ^{
                scan();
            });
        }
    }
}
