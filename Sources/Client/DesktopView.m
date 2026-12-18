#import "ClientApp.h"
#import "DesktopView.h"
#import "Preferences.h"

@implementation MWDesktopView {
    Twin *window;
    NSDictionary *source;
    __weak Link *channel;
    NSString *title;
    MWViewMode requested;
    uint32_t serial;
    enum { AwaitingFrame, OrderedBehind, Presented } presentation;
    BOOL dismissed;
    __weak Twin *restoring;
    double restoreUntil;
}
- (Twin *)desktopWindow {
    return window;
}
- (NSString *)desktopTitle {
    return source ? title : nil;
}
- (BOOL)desktopLive {
    return window && requested == MWViewLive;
}
- (BOOL)desktopSpaceActive {
    return window && (window.changing || ((window.styleMask & NSWindowStyleMaskFullScreen) &&
                                           (window.keyWindow || window.onActiveSpace)));
}
- (BOOL)desktopPending {
    return window && presentation == AwaitingFrame;
}
- (BOOL)stageBackgroundDesktop {
    if (![self desktopPending] || !window.ready || (NSApp.active && [_owner isSelected]) || NSApp.hidden || window.miniaturized || isLocked())
        return NO;
    // The first usable preview can finish opening without taking focus or
    // entering a new Space. Leave live input off until the desktop is selected.
    presentation = OrderedBehind;
    [window orderBack:nil];
    return YES;
}
- (BOOL)desktopNeedsForeground {
    return [self desktopPending] || (presentation == OrderedBehind && window.keyWindow);
}
// A hidden mirror cannot take focus yet. Yield the desktop input route before
// sending restore, then wait for the host to confirm this exact window.
- (void)beginDesktopRestore:(Twin *)target {
    if (window.keyWindow) {
        restoring = target;
        restoreUntil = now() + 3;
    }
}
- (void)finishDesktopRestore:(Twin *)front {
    if (!restoring || restoring != front || !front.ready || !window.keyWindow || now() >= restoreUntil ||
        [front.row[@"hidden"] boolValue] || [front.row[@"mini"] boolValue])
        return;
    restoring = nil;
    front.indirect = YES;
    if (front.miniaturized)
        [front deminiaturize:nil];
    [front makeKeyAndOrderFront:nil];
    front.indirect = NO;
    [self updateDesktopMode];
}
- (void)updateDesktopMode {
    if (!source || !channel)
        return;
    if (restoring && (!(NSApp.active && [_owner isSelected]) || !window.keyWindow || !restoring.row || now() >= restoreUntil))
        restoring = nil;
    BOOL active = (NSApp.active && [_owner isSelected]) && !restoring && ([self desktopPending] || (window.keyWindow && !window.miniaturized));
    MWViewMode next = !window ? MWViewOff : active ? MWViewLive : MWViewPreview;
    if (requested == next && !MWDesktopNeedsRefresh(source, requested, serial))
        return;
    requested = next;
    [channel post:@{@"op" : @"view", @"display" : source[@"display"], @"rect" : source[@"rect"],
                    @"mode" : @(next), @"token" : @(++serial)}];
}
- (void)desktopClosed:(Twin *)w {
    if (w != window)
        return;
    dismissed = YES;
    [_owner releaseKeys];
    window = nil;
    [self updateDesktopMode];
    updateMenus();
    [_owner desktopDidClose];
}
- (void)removeDisplay {
    Twin *old = window;
    restoring = nil;
    window = nil;
    source = nil;
    requested = MWViewOff;
    [old discard];
    updateMenus();
}
- (void)resetDesktop {
    channel = nil;
    dismissed = NO;
    serial = 0;
    [self removeDisplay];
}
- (void)createDesktop {
    NSDictionary *row = @{@"id" : @(MWDesktopID), @"rect" : source[@"rect"], @"title" : title};
    presentation = AwaitingFrame;
    window = createTwin(row);
    window.session = _owner;
    [window applyRow:row];
    [self updateDesktopMode];
    updateMenus();
}
- (void)desktopList:(NSDictionary *)info session:(Link *)session user:(NSString *)user {
    if (![info isKindOfClass:NSDictionary.class] || ![info[@"display"] isKindOfClass:NSNumber.class] ||
        ![info[@"display"] unsignedIntValue] || !goodRect(unpack(info[@"rect"]))) {
        if (source)
            [self removeDisplay];
        return;
    }
    if (![info[@"display"] isEqual:source[@"display"]] || ![info[@"rect"] isEqual:source[@"rect"]]) {
        BOOL reopen = window != nil;
        [self removeDisplay];
        channel = session;
        title = [NSString stringWithFormat:@"%@ 桌面", user.length ? user : @"远程"];
        source = info;
        if (!dismissed && (reopen || ![_owner preference:MWManualDesktop]))
            [self createDesktop];
        else
            updateMenus();
    } else {
        source = info;
    }
}
- (void)showDesktop {
    if (!source)
        return;
    if (!window) {
        dismissed = NO;
        [self createDesktop];
        return;
    }
    if (!window.ready)
        return;
    BOOL fullscreen = presentation != Presented && ![_owner preference:MWDesktopWindowed];
    presentation = Presented;
    if (window.miniaturized)
        [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
    [self updateDesktopMode];
    if (fullscreen && !(window.styleMask & NSWindowStyleMaskFullScreen))
        [window toggleFullScreen:nil];
}
- (BOOL)desktopReadyForInput:(NSDictionary *)video {
    return [self desktopLive] && presentation == Presented && window.visible && window.epoch &&
           [source[@"mode"] isEqual:@(MWViewLive)] && [source[@"token"] isEqual:@(serial)] &&
           [video[@"id"] isEqual:@(MWDesktopID)] && [video[@"epoch"] isEqual:@(window.epoch)];
}
- (void)desktopEvent:(NSString *)op data:(NSDictionary *)data focused:(NSDictionary *)focused {
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:data ?: @{}];
    event[@"op"] = op;
    event[@"id"] = focused[@"id"];
    event[@"pid"] = focused[@"pid"];
    [channel post:@{@"op" : @"desktopInput", @"display" : source[@"display"],
                    @"token" : @(serial), @"event" : event}];
}
- (void)desktopPreview:(NSData *)data token:(uint32_t)token {
    if (window && token == serial && (requested == MWViewPreview || !window.ready))
        [window still:data];
}
@end
