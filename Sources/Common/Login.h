#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

// A short viewer lease independent of the video cadence. Don't admit normal desktop input into this channel.
static NSString *const MWAllowLogin = @"AllowLockScreen";
static const double MWLoginLifetime = 1.25;
static inline uint32_t MWLoginEpoch(id value) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID())
        return 0;
    uint32_t n = [value unsignedIntValue];
    return [value isEqual:@(n)] ? n : 0;
}

static inline BOOL MWLoginRequest(id op) {
    return [op isEqual:@"loginFrame"] || [op isEqual:@"loginPreview"];
}
static inline BOOL MWLoginCommand(id op) {
    return MWLoginRequest(op) || [op isEqual:@"loginPress"] || [op isEqual:@"loginEnd"];
}
static inline BOOL MWLoginUUID(id value) {
    return [value isKindOfClass:NSString.class] && [value length] == 36 &&
           [[NSUUID alloc] initWithUUIDString:value] != nil;
}
static inline BOOL MWLoginFresh(double at, double current) {
    return at > 0 && current >= at && current - at <= MWLoginLifetime;
}
static inline BOOL MWLoginTicket(id supplied, NSString *ticket, double issued, NSString *last,
                                 double previous, double current) {
    return MWLoginUUID(supplied) && (([ticket isEqual:supplied] && MWLoginFresh(issued, current)) ||
                                     ([last isEqual:supplied] && MWLoginFresh(previous, current)));
}
static inline BOOL MWCanPost(BOOL paused, NSString *op) {
    return [op isEqual:@"ping"] || (paused == MWLoginCommand(op));
}
static inline BOOL MWLoginKey(id code, id flags) {
    if (![code isKindOfClass:NSNumber.class] || ![flags isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)code) == CFBooleanGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)flags) == CFBooleanGetTypeID())
        return NO;
    unsigned int k = [code unsignedIntValue], f = [flags unsignedIntValue];
    if (![code isEqual:@(k)] || ![flags isEqual:@(f)] ||
        (f & ~(kCGEventFlagMaskShift | kCGEventFlagMaskAlternate | kCGEventFlagMaskAlphaShift)))
        return NO;
    // Printing keys, Return, Delete and numeric keypad. No Tab, Escape, function or media keys.
    return (k <= 51 && k != 48) || k == 65 || k == 67 || k == 69 || k == 75 || k == 76 || k == 78 ||
           k == 81 || (k >= 82 && k <= 89) || k == 91 || k == 92;
}
static inline BOOL MWLoginTarget(pid_t expected, pid_t current, uint32_t display, uint32_t active,
                                 BOOL secure, BOOL authorized) {
    return expected > 1 && current == expected && display && display == active && secure && authorized;
}
