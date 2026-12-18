#import "VideoSurface.h"
#import "Preferences.h"
#import "Windows.h"
#import "Desktop.h"
#import "DesktopView.h"
#import "TransferUI.h"
BOOL command(Twin *w, NSString *op, NSDictionary *data) {
    return [w.session command:w op:op data:data];
}
BOOL authorized(Twin *w) {
    return [w.session authorized:w];
}
static void focusWindow(Twin *w, BOOL restore) {
    [w.session focusWindow:w restore:restore];
}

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
// The notice sits above both stills and the video surface. Leave focus and
// hit testing with the canvas, including in a native full-screen Space.
@interface MWInputNotice : NSView
@end
@implementation MWInputNotice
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
    if (w.desktop) {
        CGPoint point;
        NSPoint location = [w.contentView convertPoint:p fromView:nil];
        return MWDesktopPoint(location, s, unpack(w.row[@"rect"]).size, &point) ? point : NSMakePoint(-1, -1);
    }
    return NSMakePoint(MIN(.99999, MAX(0, p.x / MAX(1, s.width))), MIN(.99999, MAX(0, 1 - p.y / MAX(1, s.height))));
}
static void pointer(Twin *w, NSEvent *e, NSString *t) {
    NSPoint p = unit(w, e);
    if (p.x < 0) {
        if ([t isEqual:@"up"])
            [w.session releaseKeys];
        return;
    }
    CGFloat y = e.type == NSEventTypeScrollWheel ? e.scrollingDeltaY : 0,
            x = e.type == NSEventTypeScrollWheel ? e.scrollingDeltaX : 0;
    if (e.type == NSEventTypeScrollWheel && [w.session preference:MWReverseScroll]) {
        x = -x;
        y = -y;
    }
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
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (![(Twin *)self.window session].transfers.acceptsDrop || !(sender.draggingSourceOperationMask & NSDragOperationCopy))
        return NSDragOperationNone;
    NSArray<NSPasteboardItem *> *items = sender.draggingPasteboard.pasteboardItems;
    return items.count == 1 && [items.firstObject.types containsObject:NSPasteboardTypeFileURL]
               ? NSDragOperationCopy
               : NSDragOperationNone;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return [self draggingEntered:sender];
}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return [self draggingEntered:sender] == NSDragOperationCopy;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (![self prepareForDragOperation:sender])
        return NO;
    NSString *value = [sender.draggingPasteboard.pasteboardItems.firstObject stringForType:NSPasteboardTypeFileURL];
    return value.length && [[(Twin *)self.window session].transfers sendFile:[NSURL URLWithString:value] inWindow:self.window];
}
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
    if (w.desktop) {
        pointer(w, e, @"down");
        return;
    }
    _light = traffic(w, unit(w, e));
    if (_light)
        return;
    NSPoint p = e.locationInWindow;
    NSSize s = w.contentView.bounds.size;
    _resize = s.width - p.x < 20 && p.y < 20;
    if (!MWTransient(w.row) && ![w.row[@"full"] boolValue] && (_resize || (p.y > s.height - 26 && p.x > 85))) {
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
@implementation Twin {
    MWInputNotice *inputNotice;
}
- (void)updateInputNotice {
    if (!self.session.keyboardPaused || (!self.desktop && !self.keyWindow)) {
        if (!inputNotice)
            return;
        self.contentView.accessibilityLabel = nil;
        [inputNotice removeFromSuperview];
        inputNotice = nil;
        return;
    }
    if (inputNotice)
        return;
    NSView *root = self.contentView;
    inputNotice = [MWInputNotice new];
    inputNotice.translatesAutoresizingMaskIntoConstraints = NO;
    inputNotice.wantsLayer = YES;
    inputNotice.layer.backgroundColor = [NSColor colorWithWhite:.10 alpha:.92].CGColor;
    inputNotice.layer.cornerRadius = 14;
    NSImageView *lock = [NSImageView imageViewWithImage:
        [NSImage imageWithSystemSymbolName:@"lock.fill" accessibilityDescription:nil]];
    lock.contentTintColor = NSColor.systemYellowColor;
    NSTextField *label = [NSTextField labelWithString:@"远端安全输入 · 键盘已暂停"];
    root.accessibilityLabel = label.stringValue;
    label.textColor = NSColor.whiteColor;
    label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    label.translatesAutoresizingMaskIntoConstraints = lock.translatesAutoresizingMaskIntoConstraints = NO;
    [inputNotice addSubview:lock];
    [inputNotice addSubview:label];
    [root addSubview:inputNotice];
    [NSLayoutConstraint activateConstraints:@[
        [inputNotice.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [inputNotice.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-12],
        [inputNotice.widthAnchor constraintLessThanOrEqualToAnchor:root.widthAnchor constant:-12],
        [inputNotice.heightAnchor constraintEqualToConstant:28],
        [lock.leadingAnchor constraintEqualToAnchor:inputNotice.leadingAnchor constant:11],
        [lock.centerYAnchor constraintEqualToAnchor:inputNotice.centerYAnchor],
        [lock.widthAnchor constraintEqualToConstant:13],
        [label.leadingAnchor constraintEqualToAnchor:lock.trailingAnchor constant:5],
        [label.centerYAnchor constraintEqualToAnchor:inputNotice.centerYAnchor],
        [label.trailingAnchor constraintEqualToAnchor:inputNotice.trailingAnchor constant:-11]
    ]];
}
- (BOOL)desktop {
    return [_row[@"id"] isEqual:@(MWDesktopID)];
}
- (void)updateWindowShape {
    if (!_row || self.desktop)
        return;
    MWWindowShape shape = MWMirrorShape(_row, (self.styleMask & NSWindowStyleMaskFullScreen) != 0);
    // Both JPEG and HEVC flatten transparent corners. Clip their common
    // ancestor, without resizing the image or changing the hit-test area.
    CALayer *layer = self.contentView.layer;
    if (layer.cornerRadius == shape.radius && self.hasShadow == shape.shadow)
        return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.cornerRadius = shape.radius;
    self.hasShadow = shape.shadow;
    [CATransaction commit];
    if (shape.shadow)
        [self invalidateShadow];
}
- (BOOL)canBecomeKeyWindow {
    return !MWTransient(_row) || [_row[@"ax"] boolValue];
}
- (BOOL)canBecomeMainWindow {
    return ![_row[@"parent"] unsignedIntValue] && self.canBecomeKeyWindow;
}
- (void)sendEvent:(NSEvent *)e {
    if (!self.desktop && e.type == NSEventTypeLeftMouseDown && !self.changing && ![self.row[@"full"] boolValue] &&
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
    [self.session activateSession];
    [self updateInputNotice];
    [self.session updateVisibility];
    if (self.desktop) {
        updateMenus();
        return;
    }
    // AppKit also selects a key window when the status panel or a mirror closes.
    // Only full-screen space changes request focus here. Ordinary windows request it
    // from the user's click, key press or an explicit menu selection.
    if (!_indirect && !_changing && !transitioning && (self.styleMask & NSWindowStyleMaskFullScreen) &&
        !authorized(self))
        focusWindow(self, NO);
    updateMenus();
}
- (void)windowDidResignKey:(NSNotification *)n {
    [self updateInputNotice];
    self.dragging = NO;
    [self.session releaseKeys];
    [self.session updateVisibility];
}
- (void)windowWillClose:(NSNotification *)n {
    if (self.desktop)
        [self.session.desktopView desktopClosed:self];
}
- (void)windowDidDeminiaturize:(NSNotification *)n {
    if (!_indirect && !self.desktop)
        focusWindow(self, YES);
}
- (void)windowWillEnterFullScreen:(NSNotification *)n {
    if (self.desktop)
        _changing = YES;
}
- (void)windowWillExitFullScreen:(NSNotification *)n {
    if (self.desktop)
        _changing = YES;
}
- (void)transitionDone {
    _changing = NO;
    if (transitioning == self)
        transitioning = nil;
    [self updateWindowShape];
    updateMenus();
}
- (void)windowDidEnterFullScreen:(NSNotification *)n {
    [self transitionDone];
    if (!self.desktop)
        [self.session afterTransition:self];
}
- (void)windowDidExitFullScreen:(NSNotification *)n {
    [self transitionDone];
    if (!self.desktop)
        [self.session afterTransition:self];
}
- (void)windowDidFailToEnterFullScreen:(NSWindow *)w {
    [self transitionDone];
}
- (void)windowDidFailToExitFullScreen:(NSWindow *)w {
    [self transitionDone];
}
- (void)toggleFullScreen:(id)sender {
    if (self.desktop) {
        if (!_changing && !transitioning)
            [super toggleFullScreen:sender];
        return;
    }
    if (!_changing && !MWTransient(_row))
        command(self, @"full", @{@"value" : @(![_row[@"full"] boolValue])});
}
- (void)alignFullscreen {
    if (self.desktop || !_row || MWTransient(_row) || self.miniaturized || !self.visible || !_ready || !NSApp.active)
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
    [self updateInputNotice];
    if (self.desktop) {
        _seen = now();
        self.title = row[@"title"];
        return;
    }
    [self updateWindowShape];
    _seen = now();
    self.title = [NSString stringWithFormat:@"%@ · %@%@", self.session.displayName ?: @"融窗", row[@"title"],
                                            [row[@"ax"] boolValue]           ? @""
                                            : [row[@"otherSpace"] boolValue] ? @" 〔其他空间〕"
                                                                             : @" 〔仅预览〕"];
    // A child must not be ordered independently while its owner is missing,
    // minimized or moving to another Space.
    if (_changing || _dragging || [row[@"parent"] unsignedIntValue])
        return;
    _indirect = YES;
    if ([row[@"hidden"] boolValue]) {
        [self orderOut:nil];
    } else if ([row[@"mini"] boolValue]) {
        if (self.visible && !self.miniaturized && !(self.styleMask & NSWindowStyleMaskFullScreen))
            [self miniaturize:nil];
    } else {
        // Even ordering below an off-Space sibling can make AppKit jump to
        // that Space. Keep the preview and menu current, and only present
        // the window once the user leaves the desktop or explicitly picks it.
        if (!self.session.isSelected || self.session.desktopView.desktopSpaceActive) {
            _indirect = NO;
            return;
        }
        if (self.miniaturized)
            [self deminiaturize:nil];
        if (![row[@"full"] boolValue] && !(self.styleMask & NSWindowStyleMaskFullScreen) && now() > _holdFrame) {
            NSRect f = localFrame(row[@"rect"]);
            if (!NSEqualRects(self.frame, f))
                [self setFrame:f display:YES];
        }
        if (_ready && !self.visible && !self.miniaturized) {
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
    self.currentFrame = YES;
    if (!_ready) {
        _ready = YES;
        [self applyRow:_row];
        if (self.hasShadow)
            [self invalidateShadow];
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
        _player = MWAttachPlayer(_surface, self.desktop);
        [root addSubview:_surface positioned:NSWindowBelow relativeTo:inputNotice];
    }
    if (_surface.hidden || [(Canvas *)root image]) {
        _surface.hidden = NO;
        [(Canvas *)root setImage:nil];
    }
    _surface.frame = root.bounds;
    BOOL accepted = MWPresentVideo(_surface, _player, s);
    [CATransaction commit];
    if (accepted)
        [self reveal];
    else
        self.currentFrame = NO;
}
- (void)discard {
    _indirect = YES;
    _row = nil;
    self.delegate = nil;
    [self.parentWindow removeChildWindow:self];
    for (NSWindow *child in self.childWindows.copy)
        if ([child isKindOfClass:Twin.class]) {
            [self removeChildWindow:child];
            [child orderOut:nil];
        }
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
    BOOL desktop = [r[@"id"] isEqual:@(MWDesktopID)];
    if (desktop) {
        NSRect visible = NSScreen.screens.firstObject.visibleFrame;
        CGFloat scale = MIN(visible.size.width * .78 / bounds.size.width, visible.size.height * .78 / bounds.size.height);
        bounds.size = NSMakeSize(round(bounds.size.width * scale), round(bounds.size.height * scale));
        bounds.origin = NSMakePoint(NSMidX(visible) - bounds.size.width / 2, NSMidY(visible) - bounds.size.height / 2);
    }
    if ([r[@"full"] boolValue])
        bounds = NSMakeRect(120, 120, 1280, 720);
    Twin *w = [[Twin alloc] initWithContentRect:bounds
                                      styleMask:(desktop ? NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                         : NSWindowStyleMaskBorderless) | NSWindowStyleMaskMiniaturizable |
                                                NSWindowStyleMaskResizable
                                        backing:NSBackingStoreBuffered
                                          defer:NO];
    w.tabbingMode = NSWindowTabbingModeDisallowed;
    w.restorable = NO;
    w.releasedWhenClosed = NO;
    w.excludedFromWindowsMenu = YES;
    w.collectionBehavior =
        NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorFullScreenDisallowsTiling;
    if (MWTransient(r)) {
        w.styleMask = NSWindowStyleMaskBorderless;
        w.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    }
    w.delegate = w;
    w.movable = NO;
    w.backgroundColor = NSColor.clearColor;
    w.opaque = NO;
    w.hasShadow = desktop;
    w.acceptsMouseMovedEvents = YES;
    if (desktop) {
        w.movable = YES;
        w.opaque = YES;
        w.backgroundColor = NSColor.blackColor;
        w.contentAspectRatio = unpack(r[@"rect"]).size;
        w.contentMinSize = NSMakeSize(320, 180);
    }
    Canvas *canvas = [[Canvas alloc] initWithFrame:NSMakeRect(0, 0, bounds.size.width, bounds.size.height)];
    [canvas registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    canvas.imageScaling = desktop ? NSImageScaleProportionallyUpOrDown : NSImageScaleAxesIndependently;
    canvas.wantsLayer = YES;
    canvas.layer.cornerCurve = kCACornerCurveContinuous;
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
                                              if (e.keyCode == 2 && w.session.desktopView.desktopTitle && mods == (NSEventModifierFlagCommand |
                                                                           NSEventModifierFlagShift))
                                                  return e;
                                              if (w.desktop && e.keyCode == 13 && mods == NSEventModifierFlagCommand) {
                                                  if (down && !e.isARepeat)
                                                      [w performClose:nil];
                                                  return nil;
                                              }
                                              if (e.keyCode == 3 && mods == (NSEventModifierFlagCommand |
                                                                             NSEventModifierFlagControl)) {
                                                  if (down && !e.isARepeat)
                                                      [w toggleFullScreen:nil];
                                                  return nil;
                                              }
                                              if ((mods & NSEventModifierFlagCommand) &&
                                                  (e.keyCode == 12 || e.keyCode == 4 || e.keyCode == 43 ||
                                                   [w.session preference:MWKeepShortcuts]))
                                                  return e;
                                              if (!authorized(w)) {
                                                  if (down && !e.isARepeat)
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
