#import "Catalog.h"
#import "DesktopSource.h"
#import "Access.h"
#import "Capture.h"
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
static NSDictionary *catalog(SCShareableContent *c) {
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableDictionary *map = [NSMutableDictionary dictionary], *owners = [NSMutableDictionary dictionary],
                        *refs = [NSMutableDictionary dictionary];
    NSMutableOrderedSet *ids = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary *parents = [NSMutableDictionary dictionary];
    for (SCWindow *w in c.windows) {
        pid_t p = w.owningApplication.processID;
        if (p <= 1 || p == getpid() || w.windowID == MWDesktopID || !goodRect(w.frame))
            continue;
        NSRunningApplication *a = owners[@(p)] ?: [NSRunningApplication runningApplicationWithProcessIdentifier:p];
        if (!eligible(a))
            continue;
        owners[@(p)] = a;
        map[@(w.windowID)] = w;
        [ids addObject:@(w.windowID)];
    }
    pid_t current = active();
    unsigned focus = 0;
    for (NSRunningApplication *a in owners.allValues) {
        pid_t p = a.processIdentifier;
        id app = appRef(p);
        if (current == p) {
            id f = av(app, @"AXFocusedWindow");
            focus = wid(sheet(f) ?: f);
        }
        NSMutableArray *all = [NSMutableArray arrayWithArray:av(app, @"AXWindows") ?: @[]];
        for (NSString *attr in @[ @"AXFocusedWindow", @"AXMainWindow" ]) {
            id main = av(app, attr);
            if (main && ![all containsObject:main])
                [all addObject:main];
        }
        for (id w in all) {
            unsigned key = wid(w);
            if (!key)
                continue;
            NSString *sub = av(w, @"AXSubrole");
            if (![@[ @"AXStandardWindow", @"AXDialog", @"AXSystemDialog", @"AXFloatingWindow" ]
                    containsObject:sub ?: @""] &&
                !isRole(w, @"AXSheet"))
                continue;
            refs[@(key)] = w;
            if (!map[@(key)] && ([av(w, @"AXMinimized") boolValue] || a.hidden))
                [ids addObject:@(key)];
            id modal = sheet(w);
            unsigned child = wid(modal);
            if (child && key != child) {
                refs[@(child)] = modal;
                parents[@(child)] = @(key);
            }
        }
    }
    NSMutableSet *visibleSpaces = [NSMutableSet set], *fullSpaces = [NSMutableSet set];
    for (NSDictionary *d in spacesFor(nil)) {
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
        SCWindow *w = map[k];
        id ax = refs[k];
        pid_t p = w.owningApplication.processID;
        if (!w && ax)
            AXUIElementGetPid((__bridge AXUIElementRef)ax, &p);
        NSRunningApplication *a = owners[@(p)];
        if (!a)
            continue;
        BOOL remoteSpace = NO, fullSpace = NO;
        if (w && (!w.isOnScreen || !ax)) {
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
        if (w && !w.isOnScreen && [av(ax, @"AXSubrole") isEqual:@"AXFloatingWindow"])
            continue;
        CGRect r = w ? w.frame : box(ax);
        if (!goodRect(r) || (!parents[k] && (r.size.width < 50 || r.size.height < 32)))
            continue;
        SCDisplay *d = screenFor(r, c.displays);
        if (!d)
            continue;
        BOOL full = [av(ax, @"AXFullScreen") boolValue], mini = [av(ax, @"AXMinimized") boolValue];
        if (fullSpace && r.size.width >= d.frame.size.width * .94 && r.size.height >= d.frame.size.height * .9)
            full = YES;
        if (p == current && k.unsignedIntValue == focus && !mini && !a.hidden)
            front = focus;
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
            @"title" : title,
            @"display" : @(d.displayID),
            @"rect" : shape(CGRectOffset(r, -d.frame.origin.x, -d.frame.origin.y)),
            @"full" : @(full),
            @"mini" : @(mini),
            @"hidden" : @(a.hidden),
            @"ax" : @(ax != nil),
            @"otherSpace" : @(remoteSpace),
            @"lights" : ax && !full ? lights(ax) : @{},
            @"parent" : parents[k] ?: @0
        }];
    }
    return @{@"rows" : rows, @"front" : @(front), @"windows" : map, @"refs" : refs, @"content" : c};
}
static BOOL scanning, reading;
static NSDictionary *windows, *refs, *byID;
static NSArray *previews;
static uint32_t sequence;
static unsigned previewIndex;
static NSMutableDictionary<NSNumber *, NSNumber *> *refreshed;
static NSNumber *currentID;
static VideoLane *lane;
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
    NSNumber *f = result[@"front"];
    NSArray *rows = result[@"rows"];
    NSMutableDictionary *indexed = [NSMutableDictionary dictionary];
    NSMutableArray *keys = [NSMutableArray array];
    for (NSDictionary *r in rows) {
        NSNumber *k = r[@"id"];
        indexed[k] = r;
        if (![r[@"mini"] boolValue] && ![r[@"hidden"] boolValue] && windows[k])
            [keys addObject:k];
    }
    byID = indexed;
    if (![currentID isEqual:f]) {
        // A desktop click can move keyboard focus before key-up arrives.
        // Release keys to their original owners without cancelling the drag.
        if (desktop.mode == MWViewLive)
            releaseHeldKeys();
        currentID = f;
        previous = nil;
        lastMenu = 0;
    }
    if (![keys containsObject:f])
        f = keys.firstObject ?: @0;
    [desktop update:result[@"content"] lane:lane];
    if (desktop.mode != MWViewLive)
        [lane follow:windows[f] scale:2];
    NSDictionary *stats = lane.stats;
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
        @"rows" : rows,
        @"front" : currentID,
        @"video" : stats,
        @"desktop" : desktop.info,
        @"extra" : @(extraDisplays())
    });
    pid_t p = [indexed[currentID][@"pid"] intValue];
    if (p > 1 && !reading && now() - lastMenu > 1) {
        lastMenu = now();
        reading = YES;
        NSNumber *who = currentID;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSArray *tree = menuTreeFor(p);
            dispatch_async(dispatch_get_main_queue(), ^{
                reading = NO;
                if (!lane || isLocked() || ![currentID isEqual:who] || [previous isEqual:tree])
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
    [SCShareableContent
        getShareableContentExcludingDesktopWindows:YES
                               onScreenWindowsOnly:NO
                                 completionHandler:^(SCShareableContent *c, NSError *e) {
                                     dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                                         NSDictionary *state = c && !e && !isLocked() ? catalog(c) : nil;
                                         dispatch_async(dispatch_get_main_queue(), ^{
                                             scanning = NO;
                                             update(state);
                                         });
                                     });
                                 }];
}
void startCatalog(void) {
    lane = [VideoLane new];
    desktop = [MWDesktopSource new];
    scan();
    repeat(.38, ^{
        scan();
    });
    repeat(.12, ^{
        if (!lane || !previews.count || isLocked())
            return;
        if (congested())
            return;
        // Initial fill first, then spread background work over the next few seconds.
        double age = MAX(.55, previews.count * .3);
        for (unsigned n = 0; n < previews.count; n++) {
            NSNumber *key = previews[previewIndex++ % previews.count];
            if (refreshed[key] && now() - [refreshed[key] doubleValue] < age)
                continue;
            SCWindow *w = windows[key];
            if (w) {
                refreshed[key] = @(now());
                sendPreview(w, sequence);
            }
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
    if ([t isEqual:@"idr"]) {
        [lane keyframe];
        return;
    }
    if ([t isEqual:@"release"]) {
        releaseInput();
        return;
    }
    if ([t isEqual:@"view"]) {
        [desktop select:d lane:lane];
        scan();
        return;
    }
    if ([t isEqual:@"desktopInput"]) {
        [desktop input:d focused:currentID row:byID[currentID] window:refs[currentID]];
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
    NSString *status = @"invalid";
    @try {
        if (!refs[k] && [r[@"otherSpace"] boolValue] && [t isEqual:@"activate"]) {
            NSRunningApplication *app =
                [NSRunningApplication runningApplicationWithProcessIdentifier:[r[@"pid"] intValue]];
            if (eligible(app) && !isLocked()) {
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
