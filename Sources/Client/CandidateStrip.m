#import "CandidateStrip.h"
#import "Composition.h"
#import <ImageIO/ImageIO.h>

// A child panel follows AppKit Space transitions without becoming a second
// document, a menu entry or a local text input client.
@interface MWCandidateStrip : NSImageView
@property(copy) NSNumber *panel, *revision;
@end
static NSPanel *popup;

@implementation MWCandidateStrip
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    Twin *owner = (Twin *)self.window.parentWindow;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (!authorized(owner) || !NSPointInRect(p, self.bounds))
        return;
    command(owner, @"candidateClick", @{
        @"panel" : _panel,
        @"revision" : _revision,
        @"x" : @(p.x / NSWidth(self.bounds)),
        @"y" : @(MIN(.99999, 1 - p.y / NSHeight(self.bounds)))
    });
}
@end

void hideCandidates(void) {
    if (!popup)
        return;
    [popup.parentWindow removeChildWindow:popup];
    [popup orderOut:nil];
    popup = nil;
}
static NSImage *decodeStrip(NSString *encoded, CGSize size) {
    if (![encoded isKindOfClass:NSString.class] || encoded.length > 1400000)
        return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (!data.length)
        return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source)
        return nil;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CGImageRef image = NULL;
    if ([(__bridge id)CGImageSourceGetType(source) isEqual:@"public.png"] &&
        [properties[(id)kCGImagePropertyPixelWidth] integerValue] == 2 * size.width &&
        [properties[(id)kCGImagePropertyPixelHeight] integerValue] == 2 * size.height)
        image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image)
        return nil;
    NSImage *result = [[NSImage alloc] initWithCGImage:image size:size];
    CGImageRelease(image);
    return result;
}
void showCandidates(Twin *parent, NSDictionary *m) {
    if (!parent || ![parent.row[@"pid"] isEqual:m[@"pid"]])
        return;
    NSNumber *panel = m[@"panel"], *revision = m[@"revision"];
    if (!authorized(parent) || ![panel isKindOfClass:NSNumber.class] || !panel.unsignedIntValue ||
        ![revision isKindOfClass:NSNumber.class]) {
        if (popup.parentWindow == parent)
            hideCandidates();
        return;
    }
    CGRect r = unpack(m[@"rect"]);
    CGRect frame = MWPanelFrame(parent.frame, r, unpack(parent.row[@"rect"]).size);
    NSImage *strip = CGRectIsEmpty(frame) ? nil : decodeStrip(m[@"png"], r.size);
    if (!strip) {
        hideCandidates();
        return;
    }
    if (popup.parentWindow != parent) {
        hideCandidates();
        popup = [[NSPanel alloc] initWithContentRect:frame
                                          styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
        popup.title = @"MacWeave · 输入候选";
        popup.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary |
                                   NSWindowCollectionBehaviorIgnoresCycle;
        popup.excludedFromWindowsMenu = YES;
        popup.releasedWhenClosed = NO;
        popup.hidesOnDeactivate = YES;
        popup.opaque = NO;
        popup.backgroundColor = NSColor.clearColor;
        popup.hasShadow = NO;
        MWCandidateStrip *view = [[MWCandidateStrip alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame),
                                                                                    NSHeight(frame))];
        view.imageScaling = NSImageScaleAxesIndependently;
        popup.contentView = view;
        [parent addChildWindow:popup ordered:NSWindowAbove];
    }
    MWCandidateStrip *view = (MWCandidateStrip *)popup.contentView;
    view.panel = panel;
    view.revision = revision;
    view.image = strip;
    [popup setFrame:frame display:YES];
    [popup orderFront:nil];
}
