#import "Windows.h"
static NSRect screenFrame(void) {
    return NSScreen.screens.firstObject.frame;
}
static NSRect localFrame(NSArray *shape) {
    NSRect f = screenFrame(), r = unpack(shape);
    r.origin.y = NSMaxY(f) - NSMaxY(r);
    r.origin.x += NSMinX(f);
    if (NSMaxX(r) < 80 || NSMinX(r) > NSMaxX(f) - 80 || NSMaxY(r) < 50 || NSMaxY(r) > NSMaxY(f))
        r.origin = NSMakePoint(80, NSMaxY(f) - r.size.height - 42);
    return r;
}
Twin *keyTwin(void) {
    return [NSApp.keyWindow isKindOfClass:Twin.class] ? (Twin *)NSApp.keyWindow : nil;
}
@interface Surface : NSView
@end
@implementation Surface
- (NSView *)hitTest:(NSPoint)p {
    return nil;
}
@end
@interface Canvas : NSImageView
@property NSRect original;
@property NSPoint anchor;
@property BOOL resize, moved;
@property(copy) NSString *light;
@property double lastMove;
@end
static NSString *traffic(Twin *w, NSPoint normalized) {
    if ([w.row[@"full"] boolValue])
        return nil;
    NSSize s = unpack(w.row[@"rect"]).size;
    NSPoint p = NSMakePoint(normalized.x * s.width, normalized.y * s.height);
    for (NSString *k in w.row[@"lights"])
        if (NSPointInRect(p, NSInsetRect(unpack(w.row[@"lights"][k]), -1, -1)))
            return k;
    return nil;
}
static NSPoint unit(Twin *w, NSEvent *e) {
    NSPoint p = e.locationInWindow;
    NSSize s = w.contentView.bounds.size;
    return NSMakePoint(MIN(.99999, MAX(0, p.x / MAX(1, s.width))), MIN(.99999, MAX(0, 1 - p.y / MAX(1, s.height))));
}
static void pointer(Twin *w, NSEvent *e, NSString *t) {
    NSPoint p = unit(w, e);
    CGFloat y = e.type == NSEventTypeScrollWheel ? e.scrollingDeltaY : 0,
            x = e.type == NSEventTypeScrollWheel ? e.scrollingDeltaX : 0;
    if (e.type == NSEventTypeScrollWheel && !e.hasPreciseScrollingDeltas) {
        x *= 12;
        y *= 12;
    }
    command(
        w, t, @{
            @"x" : @(p.x),
            @"y" : @(p.y),
            @"dx" : @(round(x)),
            @"dy" : @(round(y)),
            @"button" : @(e.buttonNumber == 1),
            @"flags" : @(e.modifierFlags),
            @"clicks" : @(([t isEqual:@"down"] || [t isEqual:@"up"]) ? e.clickCount : 1)
        });
}
@implementation Canvas
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)mouseDown:(NSEvent *)e {
    Twin *w = (Twin *)self.window;
    _light = nil;
    w.dragging = NO;
    if (!authorized(w)) {
        focusWindow(w, NO);
        return;
    }
    _light = traffic(w, unit(w, e));
    if (_light)
        return;
    NSPoint p = e.locationInWindow;
    NSSize s = w.contentView.bounds.size;
    _resize = s.width - p.x < 20 && p.y < 20;
    if (![w.row[@"full"] boolValue] && (_resize || (p.y > s.height - 26 && p.x > 85))) {
        _anchor = [w convertPointToScreen:p];
        _original = w.frame;
        w.dragging = YES;
        _moved = NO;
        return;
    }
    pointer(w, e, @"down");
}
- (void)mouseDragged:(NSEvent *)e {
    Twin *w = (Twin *)self.window;
    if (_light)
        return;
    if (!w.dragging) {
        pointer(w, e, @"drag");
        return;
    }
    NSPoint p = [w convertPointToScreen:e.locationInWindow];
    CGFloat dx = round(p.x - _anchor.x), dy = round(p.y - _anchor.y);
    if (!_moved && hypot(dx, dy) < 3)
        return;
    _moved = YES;
    NSRect frame = _original;
    if (_resize) {
        frame.size.width = MAX(180, frame.size.width + dx);
        frame.size.height = MAX(106, frame.size.height - dy);
        frame.origin.y = NSMaxY(_original) - frame.size.height;
    } else {
        frame.origin.x += dx;
        frame.origin.y += dy;
    }
    if (NSIntersectsRect(NSInsetRect(screenFrame(), 30, 30), frame))
        [w setFrame:frame display:YES];
}
- (void)mouseUp:(NSEvent *)e {
    Twin *w = (Twin *)self.window;
    if (_light) {
        NSString *c = _light;
        _light = nil;
        if ([c isEqual:traffic(w, unit(w, e))])
            command(w, @"button", @{@"color" : c, @"bounds" : w.row[@"lights"][c]});
        return;
    }
    if (w.dragging) {
        w.dragging = NO;
        if (_moved) {
            NSRect r = w.frame;
            r.origin.y = NSMaxY(screenFrame()) - NSMaxY(r);
            r.origin.x -= NSMinX(screenFrame());
            if (command(w, @"place", @{@"rect" : shape(r), @"display" : w.row[@"display"]}))
                w.holdFrame = now() + .9;
            return;
        }
        pointer(w, e, @"down");
    }
    pointer(w, e, @"up");
}
- (void)rightMouseDown:(NSEvent *)e {
    Twin *w = (Twin *)self.window;
    if (!authorized(w)) {
        focusWindow(w, NO);
        return;
    }
    pointer(w, e, @"down");
}
- (void)rightMouseUp:(NSEvent *)e {
    pointer((Twin *)self.window, e, @"up");
}
- (void)rightMouseDragged:(NSEvent *)e {
    pointer((Twin *)self.window, e, @"drag");
}
- (void)mouseMoved:(NSEvent *)e {
    if (now() - _lastMove < .012)
        return;
    _lastMove = now();
    pointer((Twin *)self.window, e, @"move");
}
- (void)scrollWheel:(NSEvent *)e {
    pointer((Twin *)self.window, e, @"scroll");
}
@end
static __weak Twin *transitioning;
@implementation Twin
- (BOOL)canBecomeKeyWindow {
    return YES;
}
- (BOOL)canBecomeMainWindow {
    return YES;
}
- (void)sendEvent:(NSEvent *)e {
    if (e.type == NSEventTypeLeftMouseDown && !self.changing && ![self.row[@"full"] boolValue] &&
        self.frame.size.width - e.locationInWindow.x < 21 && e.locationInWindow.y < 21) {
        [self.contentView mouseDown:e];
        return;
    }
    if (self.dragging && e.type == NSEventTypeLeftMouseDragged) {
        [self.contentView mouseDragged:e];
        return;
    }
    if (self.dragging && e.type == NSEventTypeLeftMouseUp) {
        [self.contentView mouseUp:e];
        return;
    }
    [super sendEvent:e];
}
- (void)windowDidBecomeKey:(NSNotification *)n {
    // AppKit also selects a key window when the status panel or a mirror closes.
    // Only full-screen space changes request focus here. Ordinary windows request it
    // from the user's click, key press or an explicit menu selection.
    if (!_indirect && !_changing && !transitioning && (self.styleMask & NSWindowStyleMaskFullScreen) &&
        !authorized(self))
        focusWindow(self, NO);
    updateMenus();
}
- (void)windowDidResignKey:(NSNotification *)n {
    self.dragging = NO;
    releaseKeys();
}
- (void)windowDidDeminiaturize:(NSNotification *)n {
    if (!_indirect)
        focusWindow(self, YES);
}
- (void)transitionDone {
    _changing = NO;
    if (transitioning == self)
        transitioning = nil;
    updateMenus();
}
- (void)windowDidEnterFullScreen:(NSNotification *)n {
    [self transitionDone];
    afterTransition(self);
}
- (void)windowDidExitFullScreen:(NSNotification *)n {
    [self transitionDone];
    afterTransition(self);
}
- (void)windowDidFailToEnterFullScreen:(NSWindow *)w {
    [self transitionDone];
}
- (void)windowDidFailToExitFullScreen:(NSWindow *)w {
    [self transitionDone];
}
- (void)toggleFullScreen:(id)sender {
    if (!_changing)
        command(self, @"full", @{@"value" : @(![_row[@"full"] boolValue])});
}
- (void)alignFullscreen {
    if (!_row || self.miniaturized || !self.visible || !_ready || !NSApp.active)
        return;
    if (_changing && now() - _transition > 4)
        [self transitionDone];
    if (transitioning || _changing || now() - _transition < 1.8)
        return;
    BOOL local = (self.styleMask & NSWindowStyleMaskFullScreen) != 0;
    if (local == [_row[@"full"] boolValue])
        return;
    transitioning = self;
    _changing = YES;
    _transition = now();
    [super toggleFullScreen:nil];
}
- (void)applyRow:(NSDictionary *)row {
    _row = row;
    self.contentView.layer.cornerRadius = [row[@"full"] boolValue] ? 0 : 10;
    _seen = now();
    self.title = [NSString stringWithFormat:@"融窗 · %@%@", row[@"title"],
                                            [row[@"ax"] boolValue]           ? @""
                                            : [row[@"otherSpace"] boolValue] ? @" 〔其他空间〕"
                                                                             : @" 〔仅预览〕"];
    if (_changing || _dragging)
        return;
    _indirect = YES;
    if ([row[@"hidden"] boolValue]) {
        [self orderOut:nil];
    } else if ([row[@"mini"] boolValue]) {
        if (self.visible && !self.miniaturized && !(self.styleMask & NSWindowStyleMaskFullScreen))
            [self miniaturize:nil];
    } else {
        if (self.miniaturized)
            [self deminiaturize:nil];
        if (![row[@"full"] boolValue] && !(self.styleMask & NSWindowStyleMaskFullScreen) && now() > _holdFrame) {
            NSRect f = localFrame(row[@"rect"]);
            if (!NSEqualRects(self.frame, f))
                [self setFrame:f display:YES];
        }
        if (_ready && !self.visible) {
            Twin *key = keyTwin();
            if (key && key != self && key.visible && !(key.styleMask & NSWindowStyleMaskFullScreen) && NSApp.active)
                [self orderWindow:NSWindowBelow relativeTo:key.windowNumber];
            else
                [self orderBack:nil];
        }
    }
    _indirect = NO;
}
- (void)reveal {
    if (!_ready) {
        _ready = YES;
        [self applyRow:_row];
    }
}
- (void)still:(NSData *)image {
    NSImage *i = [[NSImage alloc] initWithData:image];
    if (!i)
        return;
    if (_surface && !_surface.hidden) {
        [_player flushAndRemoveImage];
        [_surface removeFromSuperview];
        _surface = nil;
        _player = nil;
    }
    [(Canvas *)self.contentView setImage:i];
    [self reveal];
}
- (void)presentSample:(CMSampleBufferRef)s {
    NSView *root = self.contentView;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!_surface) {
        _surface = [[Surface alloc] initWithFrame:root.bounds];
        _surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _surface.wantsLayer = YES;
        _player = [AVSampleBufferDisplayLayer layer];
        _player.videoGravity = AVLayerVideoGravityResize;
        _player.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [_surface.layer addSublayer:_player];
        [root addSubview:_surface];
    }
    if (_surface.hidden || [(Canvas *)root image]) {
        _surface.hidden = NO;
        [(Canvas *)root setImage:nil];
    }
    _surface.frame = root.bounds;
    _player.frame = _surface.bounds;
    if (_player.status == AVQueuedSampleBufferRenderingStatusFailed)
        [_player flush];
    [_player enqueueSampleBuffer:s];
    // The video lives in a child layer. Mark its backing view dirty as well so
    // the compositor updates the window while its AppKit controls are static.
    [_surface setNeedsDisplayInRect:NSMakeRect(0, 0, 1, 1)];
    [CATransaction commit];
    [self reveal];
}
- (void)discard {
    _indirect = YES;
    _row = nil;
    self.delegate = nil;
    if (transitioning == self)
        transitioning = nil;
    [_player flushAndRemoveImage];
    [(Canvas *)self.contentView setImage:nil];
    [self orderOut:nil];
    [self close];
}
@end
Twin *createTwin(NSDictionary *r) {
    NSRect bounds = localFrame(r[@"rect"]);
    if ([r[@"full"] boolValue])
        bounds = NSMakeRect(120, 120, 1280, 720);
    Twin *w = [[Twin alloc] initWithContentRect:bounds
                                      styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable |
                                                NSWindowStyleMaskResizable
                                        backing:NSBackingStoreBuffered
                                          defer:NO];
    w.tabbingMode = NSWindowTabbingModeDisallowed;
    w.restorable = NO;
    w.releasedWhenClosed = NO;
    w.excludedFromWindowsMenu = YES;
    w.collectionBehavior =
        NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorFullScreenDisallowsTiling;
    w.delegate = w;
    w.movable = NO;
    w.backgroundColor = NSColor.clearColor;
    w.opaque = NO;
    // Each transparent mirror otherwise needs a separate live shadow mask,
    // even when only a different window is receiving video.
    w.hasShadow = NO;
    w.acceptsMouseMovedEvents = YES;
    Canvas *canvas = [[Canvas alloc] initWithFrame:NSMakeRect(0, 0, bounds.size.width, bounds.size.height)];
    canvas.imageScaling = NSImageScaleAxesIndependently;
    canvas.wantsLayer = YES;
    canvas.layer.cornerRadius = 10;
    canvas.layer.masksToBounds = YES;
    w.contentView = canvas;
    [w makeFirstResponder:canvas];
    return w;
}
void installKeys(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskKeyUp
                                          handler:^NSEvent *(NSEvent *e) {
                                              Twin *w = keyTwin();
                                              if (!w || !NSApp.active)
                                                  return e;
                                              BOOL down = e.type == NSEventTypeKeyDown;
                                              NSEventModifierFlags mods =
                                                  e.modifierFlags &
                                                  (NSEventModifierFlagControl | NSEventModifierFlagCommand |
                                                   NSEventModifierFlagShift | NSEventModifierFlagOption);
                                              if (e.keyCode == 49 && (mods & NSEventModifierFlagControl))
                                                  return e;
                                              if (e.keyCode == 3 && mods == (NSEventModifierFlagCommand |
                                                                             NSEventModifierFlagControl)) {
                                                  if (down && !e.isARepeat)
                                                      [w toggleFullScreen:nil];
                                                  return nil;
                                              }
                                              if ((mods & NSEventModifierFlagCommand) &&
                                                  (e.keyCode == 12 || e.keyCode == 4 || e.keyCode == 43))
                                                  return e;
                                              if (!authorized(w)) {
                                                  if (down)
                                                      focusWindow(w, NO);
                                                  return nil;
                                              }
                                              command(
                                                  w, @"key", @{
                                                      @"down" : @(down),
                                                      @"code" : @(e.keyCode),
                                                      @"flags" : @(e.modifierFlags),
                                                      @"repeat" : @(down && e.isARepeat)
                                                  });
                                              return nil;
                                          }];
}
