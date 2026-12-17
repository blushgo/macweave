#import <AppKit/AppKit.h>
static NSBezierPath *roundRect(NSRect r, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}
static NSColor *rgb(double r, double g, double b) {
    return [NSColor colorWithSRGBRed:r / 255 green:g / 255 blue:b / 255 alpha:1];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        for (int n = 16; n <= 512; n *= 2) {
            if (n == 64)
                continue;
            for (int scale = 1; scale <= 2; scale++) {
                int px = n * scale;
                NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                                                   pixelsWide:px
                                                                                   pixelsHigh:px
                                                                                bitsPerSample:8
                                                                              samplesPerPixel:4
                                                                                     hasAlpha:YES
                                                                                     isPlanar:NO
                                                                               colorSpaceName:NSDeviceRGBColorSpace
                                                                                  bytesPerRow:0
                                                                                 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
                CGContextScaleCTM(NSGraphicsContext.currentContext.CGContext, px / 1024., px / 1024.);
                NSBezierPath *tile = roundRect(NSMakeRect(88, 88, 848, 848), 195);
                NSGradient *gradient =
                    [[NSGradient alloc] initWithColors:@[ rgb(19, 28, 84), rgb(63, 60, 184), rgb(53, 142, 254) ]];
                [gradient drawInBezierPath:tile angle:55];
                NSBezierPath *back = roundRect(NSMakeRect(222, 370, 473, 366), 72);
                [rgb(111, 247, 238) set];
                back.lineWidth = 48;
                [back stroke];
                NSBezierPath *front = roundRect(NSMakeRect(351, 289, 453, 348), 68);
                [[[NSGradient alloc] initWithStartingColor:rgb(36, 52, 153)
                                               endingColor:rgb(62, 119, 245)] drawInBezierPath:front angle:45];
                [NSColor.whiteColor set];
                front.lineWidth = 48;
                [front stroke];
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
                [NSGraphicsContext restoreGraphicsState];
                NSString *file =
                    [NSString stringWithFormat:@"%s/icon_%dx%d%@.png", argv[1], n, n, scale == 2 ? @"@2x" : @""];
                if (![[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file
                                                                                                atomically:YES])
                    return 2;
            }
        }
        return 0;
    }
}
