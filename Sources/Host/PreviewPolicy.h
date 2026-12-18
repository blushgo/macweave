#pragma once
#import "VideoSize.h"

// One hinted surface shares the existing snapshot budget. A hint never changes
// the HEVC owner, application focus or input eligibility.
static inline double MWPreviewPeriod(bool primaryBusy, bool full, bool recentlyVisible, unsigned count) {
    if (recentlyVisible && !primaryBusy)
        return full ? .48 : .24;
    return fmax(full ? 2.0 : .6, count * .30) * (primaryBusy ? 2 : 1);
}
static inline CGSize MWPreviewSize(CGSize points, bool highResolution) {
    if (highResolution)
        return MWCaptureSize(points, 2);
    double factor = fmin(2., fmin(2560. / points.width, 1600. / points.height));
    return MWCaptureSize(points, factor);
}
