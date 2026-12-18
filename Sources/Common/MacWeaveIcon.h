#import <AppKit/AppKit.h>

static inline NSBezierPath *MWIconRect(NSRect r, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}

static inline NSColor *MWIconRGB(double r, double g, double b) {
    return [NSColor colorWithSRGBRed:r / 255 green:g / 255 blue:b / 255 alpha:1];
}

// The app icon uses a 1024-point canvas. The Dock badge fits just the tile,
// widening the window strokes and omitting the arrow at small sizes.
static inline void MWDrawMacWeaveIcon(BOOL compact) {
    NSBezierPath *tile = MWIconRect(NSMakeRect(88, 88, 848, 848), 195);
    NSGradient *gradient = [[NSGradient alloc]
        initWithColors:@[ MWIconRGB(19, 28, 84), MWIconRGB(63, 60, 184), MWIconRGB(53, 142, 254) ]];
    [gradient drawInBezierPath:tile angle:55];
    NSBezierPath *back = MWIconRect(compact ? NSMakeRect(204, 394, 470, 378) : NSMakeRect(222, 370, 473, 366), 72);
    [MWIconRGB(111, 247, 238) set];
    back.lineWidth = compact ? 62 : 48;
    [back stroke];
    NSBezierPath *front = MWIconRect(compact ? NSMakeRect(350, 252, 470, 378) : NSMakeRect(351, 289, 453, 348), 68);
    [[[NSGradient alloc] initWithStartingColor:MWIconRGB(36, 52, 153)
                                   endingColor:MWIconRGB(62, 119, 245)] drawInBezierPath:front angle:45];
    [NSColor.whiteColor set];
    front.lineWidth = back.lineWidth;
    [front stroke];
    if (compact)
        return;

    NSBezierPath *arrow = [NSBezierPath bezierPath];
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    arrow.lineWidth = 40;
    [arrow moveToPoint:NSMakePoint(489, 462)];
    [arrow lineToPoint:NSMakePoint(662, 462)];
    [arrow moveToPoint:NSMakePoint(594, 532)];
    [arrow lineToPoint:NSMakePoint(664, 462)];
    [arrow lineToPoint:NSMakePoint(594, 392)];
    [arrow stroke];
}
