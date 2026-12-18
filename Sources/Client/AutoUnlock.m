#import "AutoUnlock.h"
#import "Login.h"
#import <CommonCrypto/CommonDigest.h>
#include <limits.h>

void MWClearBytes(void *buffer, size_t count) {
    volatile uint8_t *p = buffer;
    while (count--)
        *p++ = 0;
}

BOOL MWLoginStrokes(const uint8_t *bytes, size_t count, MWLoginStroke *keys) {
    if (!bytes || !count || count > MWPasswordLimit)
        return NO;
    // Indexed by ANSI virtual key code. A hole is never a valid input byte.
    const char plain[] = "asdfhgzxcv\0bqweryt123465=97-80]ou[ip\0lj'k;\\,/nm.\0 \x60";
    const char upper[] = "ASDFHGZXCV\0BQWERYT!@#$^%+(&_*)}OU{IP\0LJ\"K:|<?NM>\0\0~";
    _Static_assert(sizeof(plain) == 52 && sizeof(upper) == 52, "ANSI key range");
    for (size_t i = 0; i < count; i++) {
        if (bytes[i] < 32 || bytes[i] > 126)
            return NO;
        const char *match = memchr(plain, bytes[i], sizeof(plain) - 1);
        if (match) {
            if (keys)
                keys[i] = (MWLoginStroke){match - plain, 0};
        } else {
            match = memchr(upper, bytes[i], sizeof(upper) - 1);
            if (!match)
                return NO;
            if (keys)
                keys[i] = (MWLoginStroke){match - upper, kCGEventFlagMaskShift};
        }
    }
    return YES;
}

static NSString *const preference = @"LocalAutoUnlockV1";
static const char service[] = "io.github.blushgo.macweave.client.unlock.v1";

// A changed default must not turn a lookup in a different keychain into a
// successful deletion. Keep the path itself out of preferences.
static NSData *storeTag(SecKeychainRef store) {
    char path[PATH_MAX + 1];
    UInt32 length = sizeof path;
    if (SecKeychainGetPath(store, &length, path) || !length || length > sizeof path)
        return nil;
    unsigned char tag[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(path, length, tag);
    return [NSData dataWithBytes:tag length:sizeof tag];
}

// Scope every operation to one local file keychain and the creator's default
// ACL. Never search the user's other keychains or prompt during a connection.
static BOOL accessItem(SecKeychainRef override, BOOL (^operation)(SecKeychainRef)) {
    Boolean previous;
    if (SecKeychainGetUserInteractionAllowed(&previous) || SecKeychainSetUserInteractionAllowed(false))
        return NO;
    SecKeychainRef store = override;
    BOOL success = NO;
    @try {
        SecKeychainStatus status = 0;
        if ((store || !SecKeychainCopyDomainDefault(kSecPreferencesDomainUser, &store)) && store &&
            !SecKeychainGetStatus(store, &status) && (status & kSecUnlockStateStatus))
            success = operation(store);
    } @finally {
        if (!override && store)
            CFRelease(store);
        SecKeychainSetUserInteractionAllowed(previous);
    }
    return success;
}

@implementation MWAutoUnlock {
    NSUserDefaults *preferences;
    id localStore;
    NSString *account, *pending;
    NSData *originalStore;
}
- (instancetype)init {
    return [self initWithDefaults:NSUserDefaults.standardUserDefaults keychain:NULL];
}
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults keychain:(SecKeychainRef)keychain {
    if ((self = [super init])) {
        preferences = defaults;
        localStore = (__bridge id)keychain;
        NSDictionary *row = [preferences dictionaryForKey:preference];
        NSString *saved = row[@"account"];
        NSData *tag = row[@"store"];
        if ([saved isKindOfClass:NSString.class] && saved.length == 81 &&
            [tag isKindOfClass:NSData.class] && tag.length == CC_SHA256_DIGEST_LENGTH &&
            [saved characterAtIndex:44] == '.' && MWLoginUUID([saved substringFromIndex:45]) &&
            [[NSData alloc] initWithBase64EncodedString:[saved substringToIndex:44] options:0].length == 32) {
            account = saved;
            originalStore = tag;
        }
    }
    return self;
}
- (BOOL)enrolled {
    return account != nil;
}
- (BOOL)enabled {
    NSDictionary *saved = [preferences dictionaryForKey:preference];
    return [account isEqual:saved[@"account"]] && [originalStore isEqual:saved[@"store"]] &&
           [saved[@"enabled"] isEqual:@YES];
}
- (BOOL)matches:(NSString *)binding {
    return binding.length == 44 && self.enabled && [account hasPrefix:binding];
}
- (void)setEnabled:(BOOL)enabled {
    [preferences setObject:@{@"account":account, @"store":originalStore, @"enabled":@(enabled)} forKey:preference];
}
- (BOOL)enroll:(NSString *)binding bytes:(const uint8_t *)bytes count:(size_t)count {
    if (account || binding.length != 44 || [[NSData alloc] initWithBase64EncodedString:binding options:0].length != 32 ||
        !MWLoginStrokes(bytes, count, NULL))
        return NO;
    NSString *item = [binding stringByAppendingFormat:@".%@", NSUUID.UUID.UUIDString];
    if (!accessItem((__bridge SecKeychainRef)localStore, ^BOOL(SecKeychainRef store) {
        self->originalStore = storeTag(store);
        if (!self->originalStore)
            return NO;
        return SecKeychainAddGenericPassword(store, sizeof(service) - 1, service, (UInt32)item.length,
            item.UTF8String, (UInt32)count, bytes, NULL) == errSecSuccess;
    }))
        return NO;
    account = item;
    [self setEnabled:YES];
    return YES;
}
- (BOOL)remove {
    pending = nil;
    if (!account)
        return YES;
    [self setEnabled:NO];
    if (!accessItem((__bridge SecKeychainRef)localStore, ^BOOL(SecKeychainRef store) {
        if (![self->originalStore isEqual:storeTag(store)])
            return NO;
        SecKeychainItemRef item = NULL;
        OSStatus result = SecKeychainFindGenericPassword(store, sizeof(service) - 1, service,
            (UInt32)self->account.length, self->account.UTF8String, NULL, NULL, &item);
        if (item) {
            result = SecKeychainItemDelete(item);
            CFRelease(item);
        }
        return result == errSecSuccess || result == errSecItemNotFound;
    }))
        return NO;
    account = nil;
    originalStore = nil;
    [preferences removeObjectForKey:preference];
    return YES;
}
- (BOOL)attempt:(NSString *)binding submit:(BOOL (^)(const MWLoginStroke *, size_t))submit {
    if (![self matches:binding] || !submit)
        return NO;
    // Fail closed across reconnects. Only a timely unlock from this viewer can rearm it.
    [self setEnabled:NO];
    BOOL sent = accessItem((__bridge SecKeychainRef)localStore, ^BOOL(SecKeychainRef store) {
        if (![self->originalStore isEqual:storeTag(store)])
            return NO;
        void *data = NULL;
        UInt32 count = 0;
        OSStatus result = SecKeychainFindGenericPassword(store, sizeof(service) - 1, service,
            (UInt32)self->account.length, self->account.UTF8String, &count, &data, NULL);
        MWLoginStroke keys[MWPasswordLimit];
        BOOL valid = result == errSecSuccess && MWLoginStrokes(data, count, keys);
        if (data) {
            MWClearBytes(data, count);
            SecKeychainItemFreeContent(NULL, data);
        }
        BOOL submitted = valid && submit(keys, count);
        MWClearBytes(keys, sizeof keys);
        return submitted;
    });
    pending = sent ? account : nil;
    return sent;
}
- (void)confirmed {
    if ([pending isEqual:account])
        [self setEnabled:YES];
    pending = nil;
}
@end
