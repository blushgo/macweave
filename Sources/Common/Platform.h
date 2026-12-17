#pragma once
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

static inline double now(void) {
    return CACurrentMediaTime();
}
static inline BOOL isLocked(void) {
    NSDictionary *d = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return !d || [d[@"CGSSessionScreenIsLocked"] boolValue] ||
           (d[@"kCGSSessionOnConsoleKey"] && ![d[@"kCGSSessionOnConsoleKey"] boolValue]);
}
static inline NSArray *shape(CGRect r) {
    return @[ @(round(r.origin.x)), @(round(r.origin.y)), @(round(r.size.width)), @(round(r.size.height)) ];
}
static inline NSRect unpack(NSArray *r) {
    if (![r isKindOfClass:NSArray.class] || r.count != 4)
        return NSZeroRect;
    for (id v in r)
        if (![v isKindOfClass:NSNumber.class])
            return NSZeroRect;
    return NSMakeRect([r[0] doubleValue], [r[1] doubleValue], [r[2] doubleValue], [r[3] doubleValue]);
}
static inline BOOL goodRect(CGRect r) {
    return isfinite(r.origin.x) && isfinite(r.origin.y) && fabs(r.origin.x) <= 65536 && fabs(r.origin.y) <= 65536 &&
           r.size.width > 2 && r.size.width <= 16384 && r.size.height > 2 && r.size.height <= 16384;
}
static inline void later(double delay, dispatch_block_t work) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   work);
}
static inline void repeat(double interval, dispatch_block_t work) {
    NSTimer *t = [NSTimer timerWithTimeInterval:interval
                                        repeats:YES
                                          block:^(NSTimer *t) {
                                              work();
                                          }];
    [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
}
