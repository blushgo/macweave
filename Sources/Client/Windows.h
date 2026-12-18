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

@interface Twin : NSWindow <NSWindowDelegate>
@property(copy) NSDictionary *row;
@property(readonly) BOOL desktop;
@property BOOL changing, indirect, dragging, ready;
@property double seen, holdFrame, transition;
@property unsigned birth, epoch;
@property(strong) AVSampleBufferDisplayLayer *player;
@property(strong) NSView *surface;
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
void focusWindow(Twin *w, BOOL restore);
BOOL command(Twin *w, NSString *op, NSDictionary *data);
BOOL authorized(Twin *w);
void releaseKeys(void);
void updateMenus(void);
void afterTransition(Twin *changed);
void showStatus(void);
void desktopClosed(Twin *window);
void updateDesktopMode(void);
