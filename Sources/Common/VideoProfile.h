#pragma once
#import <Foundation/Foundation.h>
#import "VideoSize.h"

// Limits apply to live desktop and app streams. The login viewer always
// uses its own fixed bounds and cadence. Never reconfigure the display.
static inline NSDictionary *MWDefaultVideoProfile(void) {
    return @{@"edge":@0, @"fps":@60, @"quality":@"balanced"};
}
static inline BOOL MWValidVideoProfile(id value) {
    if (![value isKindOfClass:NSDictionary.class] || [value count] != 3)
        return NO;
    for (NSString *key in @[@"edge", @"fps"]) {
        NSNumber *number = value[key];
        if (![number isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID())
            return NO;
    }
    return [@[@0, @3840, @2560, @1920] containsObject:value[@"edge"]] &&
           [@[@60, @30] containsObject:value[@"fps"]] &&
           [@[@"balanced", @"detail", @"economy"] containsObject:value[@"quality"]];
}
static inline CGSize MWLimitedSize(CGSize size, NSDictionary *profile) {
    int edge = [profile[@"edge"] intValue];
    if (!edge || !MWValidVideoSize(size.width, size.height))
        return size;
    CGFloat longSide = MAX(size.width, size.height), shortSide = MIN(size.width, size.height);
    CGFloat scale = MIN(1., MIN(edge / longSide, (edge * 9. / 16.) / shortSide));
    return MWCaptureSize(size, scale);
}
static inline int MWVideoBitrate(int width, int height, NSString *quality) {
    int base = MAX(8000000, MIN(48000000, 3 * width * height));
    if ([quality isEqual:@"detail"])
        return base * 3 / 2;
    return [quality isEqual:@"economy"] ? base / 2 : base;
}
