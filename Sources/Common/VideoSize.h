#pragma once
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdbool.h>

// One 5K frame's worth of pixels, in either orientation. NV12 needs even dimensions.
enum { MWLoginWidth = 2560, MWLoginHeight = 1440, MWLoginFPS = 30 };
enum { MWLoginPreviewWidth = 1280, MWLoginPreviewHeight = 720, MWLoginPreviewFPS = 6 };
enum { MWMaxEdge = 5120, MWMaxPixels = 5120 * 2880 };

static inline bool MWValidVideoSize(int width, int height) {
    return width >= 64 && height >= 64 && width <= MWMaxEdge && height <= MWMaxEdge && width % 2 == 0 &&
           height % 2 == 0 && width * height <= MWMaxPixels;
}

static inline CGSize MWCaptureSize(CGSize points, CGFloat scale) {
    if (!isfinite(points.width) || !isfinite(points.height) || !isfinite(scale) || points.width <= 0 ||
        points.height <= 0 || scale <= 0)
        return CGSizeZero;
    CGFloat factor = fmin(scale, MWMaxEdge / fmax(points.width, points.height));
    factor = fmin(factor, sqrt(MWMaxPixels / (points.width * points.height)));
    return CGSizeMake(fmax(64, 2 * floor(points.width * factor / 2)),
                      fmax(64, 2 * floor(points.height * factor / 2)));
}
