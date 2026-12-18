#pragma once
#import "Link.h"
#import "WindowRelations.h"

typedef struct {
    CGFloat radius;
    BOOL shadow;
} MWWindowShape;

// A full-screen notification can arrive before the corresponding catalog
// update. Keep square edges until both ends have returned to windowed mode.
static inline MWWindowShape MWMirrorShape(NSDictionary *row, BOOL localFullScreen) {
    if (localFullScreen || [row[@"full"] boolValue])
        return (MWWindowShape){0, NO};
    if (MWTransient(row) && (![row[@"kind"] isEqual:@"dialog"] || [row[@"parent"] unsignedIntValue]))
        return (MWWindowShape){10, NO};
    // Leave enough room to mask the antialiased edge of modern AppKit windows.
    if (@available(macOS 26.0, *))
        return (MWWindowShape){18, YES};
    return (MWWindowShape){10, YES};
}

@class Twin, MWDesktopView, MWTransferUI;
@protocol MWWindowSession <NSObject>
- (void)activateSession;
- (void)updateVisibility;
- (BOOL)isSelected;
- (BOOL)keyboardPaused;
- (BOOL)preference:(NSString *)key;
- (NSString *)displayName;
- (MWDesktopView *)desktopView;
- (MWTransferUI *)transfers;
- (BOOL)authorized:(Twin *)w;
- (BOOL)command:(Twin *)w op:(NSString *)op data:(NSDictionary *)data;
- (void)focusWindow:(Twin *)w restore:(BOOL)restore;
- (void)releaseKeys;
- (void)afterTransition:(Twin *)changed;
- (void)desktopDidClose;
@end

@interface Twin : NSWindow <NSWindowDelegate>
// Window numbers and process ids are only unique within their owning session.
@property(nonatomic, weak) id<MWWindowSession> session;
@property(copy) NSDictionary *row;
@property(readonly) BOOL desktop;
@property BOOL changing, indirect, dragging, ready, currentFrame;
@property double seen, holdFrame, transition;
@property unsigned birth, epoch;
@property(strong) AVSampleBufferDisplayLayer *player;
@property(strong) NSView *surface;
- (void)updateInputNotice;
- (void)applyRow:(NSDictionary *)row;
- (void)alignFullscreen;
- (void)presentSample:(CMSampleBufferRef)s;
- (void)still:(NSData *)image;
- (void)discard;
@end
Twin *createTwin(NSDictionary *r);
Twin *keyTwin(void);
void syncChildWindows(NSDictionary<NSNumber *, Twin *> *twins);
void installKeys(void);
BOOL command(Twin *w, NSString *op, NSDictionary *data);
BOOL authorized(Twin *w);
void updateMenus(void);
