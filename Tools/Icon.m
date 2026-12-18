#import "../Sources/Common/MacWeaveIcon.h"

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
                MWDrawMacWeaveIcon(NO);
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
