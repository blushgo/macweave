#import "DesktopView.h"
#import "Preferences.h"

static Twin *window;
static NSDictionary *source;
static __weak Link *channel;
static NSString *title;
static MWViewMode requested;
static uint32_t serial;
static enum { AwaitingFrame, OrderedBehind, Presented } presentation;
static BOOL dismissed;
static __weak Twin *restoring;
static double restoreUntil;

Twin *desktopWindow(void) {
    return window;
}
NSString *desktopTitle(void) {
    return source ? title : nil;
}
BOOL desktopLive(void) {
    return window && requested == MWViewLive;
}
BOOL desktopSpaceActive(void) {
    return window && (window.changing || ((window.styleMask & NSWindowStyleMaskFullScreen) &&
                                           (window.keyWindow || window.onActiveSpace)));
}
BOOL desktopPending(void) {
    return window && presentation == AwaitingFrame;
}
BOOL stageBackgroundDesktop(void) {
    if (!desktopPending() || !window.ready || NSApp.active || NSApp.hidden || window.miniaturized || isLocked())
        return NO;
    // The first usable preview can finish opening without taking focus or
    // entering a new Space. Leave live input off until the desktop is selected.
    presentation = OrderedBehind;
    [window orderBack:nil];
    return YES;
}
BOOL desktopNeedsForeground(void) {
    return desktopPending() || (presentation == OrderedBehind && window.keyWindow);
}
// A hidden mirror cannot take focus yet. Yield the desktop input route before
// sending restore, then wait for the host to confirm this exact window.
void beginDesktopRestore(Twin *target) {
    if (window.keyWindow) {
        restoring = target;
        restoreUntil = now() + 3;
    }
}
void finishDesktopRestore(Twin *front) {
    if (!restoring || restoring != front || !front.ready || !window.keyWindow || now() >= restoreUntil ||
        [front.row[@"hidden"] boolValue] || [front.row[@"mini"] boolValue])
        return;
    restoring = nil;
    front.indirect = YES;
    if (front.miniaturized)
        [front deminiaturize:nil];
    [front makeKeyAndOrderFront:nil];
    front.indirect = NO;
    updateDesktopMode();
}
void updateDesktopMode(void) {
    if (!source || !channel)
        return;
    if (restoring && (!NSApp.active || !window.keyWindow || !restoring.row || now() >= restoreUntil))
        restoring = nil;
    BOOL active = NSApp.active && !restoring && (desktopPending() || (window.keyWindow && !window.miniaturized));
    MWViewMode next = !window ? MWViewOff : active ? MWViewLive : MWViewPreview;
    if (requested == next && !MWDesktopNeedsRefresh(source, requested, serial))
        return;
    requested = next;
    [channel post:@{@"op" : @"view", @"display" : source[@"display"], @"rect" : source[@"rect"],
                    @"mode" : @(next), @"token" : @(++serial)}];
}
void desktopClosed(Twin *w) {
    if (w != window)
        return;
    dismissed = YES;
    releaseKeys();
    window = nil;
    updateDesktopMode();
    updateMenus();
    desktopDidClose();
}
static void removeDisplay(void) {
    Twin *old = window;
    restoring = nil;
    window = nil;
    source = nil;
    requested = MWViewOff;
    [old discard];
    updateMenus();
}
void resetDesktop(void) {
    channel = nil;
    dismissed = NO;
    serial = 0;
    removeDisplay();
}
static void createDesktop(void) {
    NSDictionary *row = @{@"id" : @(MWDesktopID), @"rect" : source[@"rect"], @"title" : title};
    presentation = AwaitingFrame;
    window = createTwin(row);
    [window applyRow:row];
    updateDesktopMode();
    updateMenus();
}
void desktopList(NSDictionary *info, Link *session, NSString *user) {
    if (![info isKindOfClass:NSDictionary.class] || ![info[@"display"] isKindOfClass:NSNumber.class] ||
        ![info[@"display"] unsignedIntValue] || !goodRect(unpack(info[@"rect"]))) {
        if (source)
            removeDisplay();
        return;
    }
    if (![info[@"display"] isEqual:source[@"display"]] || ![info[@"rect"] isEqual:source[@"rect"]]) {
        BOOL reopen = window != nil;
        removeDisplay();
        channel = session;
        title = [NSString stringWithFormat:@"%@ 桌面", user.length ? user.capitalizedString : @"远程"];
        source = info;
        if (!dismissed && (reopen || !MWPreference(MWManualDesktop)))
            createDesktop();
        else
            updateMenus();
    } else {
        source = info;
    }
}
void showDesktop(void) {
    if (!source)
        return;
    if (!window) {
        dismissed = NO;
        createDesktop();
        return;
    }
    if (!window.ready)
        return;
    BOOL fullscreen = presentation != Presented && !MWPreference(MWDesktopWindowed);
    presentation = Presented;
    if (window.miniaturized)
        [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
    updateDesktopMode();
    if (fullscreen && !(window.styleMask & NSWindowStyleMaskFullScreen))
        [window toggleFullScreen:nil];
}
BOOL desktopReadyForInput(NSDictionary *video) {
    return desktopLive() && presentation == Presented && window.visible && window.epoch &&
           [source[@"mode"] isEqual:@(MWViewLive)] && [source[@"token"] isEqual:@(serial)] &&
           [video[@"id"] isEqual:@(MWDesktopID)] && [video[@"epoch"] isEqual:@(window.epoch)];
}
void desktopEvent(NSString *op, NSDictionary *data, NSDictionary *focused) {
    NSMutableDictionary *event = [NSMutableDictionary dictionaryWithDictionary:data ?: @{}];
    event[@"op"] = op;
    event[@"id"] = focused[@"id"];
    event[@"pid"] = focused[@"pid"];
    [channel post:@{@"op" : @"desktopInput", @"display" : source[@"display"],
                    @"token" : @(serial), @"event" : event}];
}
void desktopPreview(NSData *data, uint32_t token) {
    if (window && token == serial && (requested == MWViewPreview || !window.ready))
        [window still:data];
}
