#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CoreGraphics/CoreGraphics.h>

enum { MWPasswordLimit = 128 };
typedef struct {
    CGKeyCode code;
    CGEventFlags flags;
} MWLoginStroke;

// Preflight the entire value before emitting even one key.
BOOL MWLoginStrokes(const uint8_t *bytes, size_t count, MWLoginStroke *keys);
void MWClearBytes(void *buffer, size_t count);

// One device's unlockDefaults domain per enrollment. There is no password getter.
// The callback must consume temporary strokes synchronously in the original viewer.
@interface MWAutoUnlock : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults keychain:(SecKeychainRef)keychain;
@property(readonly) BOOL enrolled;
@property(readonly) BOOL enabled;
- (BOOL)matches:(NSString *)binding;
- (BOOL)enroll:(NSString *)binding bytes:(const uint8_t *)bytes count:(size_t)count;
- (BOOL)remove;
- (BOOL)attempt:(NSString *)binding submit:(BOOL (^)(const MWLoginStroke *, size_t))submit;
- (void)confirmed;
@end
