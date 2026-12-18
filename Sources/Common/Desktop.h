#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>

// Reserved only on the wire. A desktop never enters the ordinary window catalog.
static const uint32_t MWDesktopID = UINT32_MAX;
static NSString *const MWShareDesktop = @"SharePrimaryDisplay";
typedef NS_ENUM(int, MWViewMode) { MWViewOff, MWViewPreview, MWViewLive };

// A rebuilt protected-process filter can stop a stream without changing
// display geometry. Only reselect after the host echoes our exact serial.
static inline BOOL MWDesktopNeedsRefresh(NSDictionary *info, MWViewMode requested, uint32_t serial) {
    return requested != MWViewOff && serial && [info[@"token"] isEqual:@(serial)] &&
           [info[@"mode"] isEqual:@(MWViewOff)];
}

static inline BOOL MWDesktopSelection(NSDictionary *d, uint32_t current, uint32_t display, NSArray *rect) {
    NSNumber *token = d[@"token"];
    return display && [d[@"display"] isEqual:@(display)] && [d[@"rect"] isEqual:rect] &&
           [token isKindOfClass:NSNumber.class] && [token isEqual:@(token.unsignedIntValue)] &&
           token.unsignedIntValue > current &&
           [@[ @(MWViewOff), @(MWViewPreview), @(MWViewLive) ] containsObject:d[@"mode"]];
}

static inline BOOL MWDesktopRoute(MWViewMode mode, uint32_t token, uint32_t display,
                                  NSDictionary *command) {
    return mode == MWViewLive && token && display && [command[@"token"] isEqual:@(token)] &&
           [command[@"display"] isEqual:@(display)];
}

// ScreenCaptureKit uses a top-left origin. AppKit events are bottom-left and
// can fall in the letterbox when the local screen has a different aspect ratio.
static inline BOOL MWDesktopPoint(CGPoint p, CGSize view, CGSize source, CGPoint *unit) {
    if (!isfinite(p.x) || !isfinite(p.y) || view.width <= 0 || view.height <= 0 ||
        source.width <= 0 || source.height <= 0)
        return NO;
    double scale = fmin(view.width / source.width, view.height / source.height);
    double width = source.width * scale, height = source.height * scale;
    double x = p.x - (view.width - width) / 2, y = p.y - (view.height - height) / 2;
    if (!(x >= 0 && x <= width && y >= 0 && y <= height && width > 0 && height > 0))
        return NO;
    *unit = CGPointMake(fmin(x / width, .99999), fmin(1 - y / height, .99999));
    return YES;
}

static inline BOOL MWScreenPoint(NSDictionary *d, CGRect screen, CGPoint *point) {
    if (![d[@"x"] isKindOfClass:NSNumber.class] || ![d[@"y"] isKindOfClass:NSNumber.class])
        return NO;
    double x = [d[@"x"] doubleValue], y = [d[@"y"] doubleValue];
    if (!(x >= 0 && x < 1 && y >= 0 && y < 1) || CGRectIsEmpty(screen))
        return NO;
    *point = CGPointMake(screen.origin.x + floor(x * screen.size.width),
                         screen.origin.y + floor(y * screen.size.height));
    return CGRectContainsPoint(screen, *point);
}
