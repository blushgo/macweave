#import "AutoUnlock.h"
#import "Login.h"
#include <assert.h>

static void mapping(void) {
    uint8_t byte = 0;
    BOOL seen[51][2] = {};
    for (int i = 0; i <= 255; i++) {
        byte = i;
        MWLoginStroke key;
        BOOL valid = MWLoginStrokes(&byte, 1, &key);
        assert(valid == (i >= 32 && i <= 126));
        if (!valid)
            continue;
        assert(MWLoginKey(@(key.code), @(key.flags)) && key.code <= 50 && key.code != 36);
        assert(!seen[key.code][!!key.flags]);
        seen[key.code][!!key.flags] = YES;
    }
    uint8_t sample[] = {'a', 'Z', '6', '^', ' ', '!', '~', '"', '|', '(', ')'};
    const CGKeyCode expected[] = {0, 6, 22, 22, 49, 18, 50, 39, 42, 25, 29};
    MWLoginStroke keys[sizeof sample];
    assert(MWLoginStrokes(sample, sizeof sample, keys));
    for (size_t i = 0; i < sizeof sample; i++) {
        assert(keys[i].code == expected[i]);
        assert(keys[i].flags == ((i == 0 || i == 2 || i == 4) ? 0 : kCGEventFlagMaskShift));
    }
    sample[4] = '\r';
    assert(!MWLoginStrokes(sample, sizeof sample, NULL));
    assert(!MWLoginStrokes(sample, 0, NULL));
    assert(!MWLoginStrokes(sample, MWPasswordLimit + 1, NULL));
}

// Optional integration test. Its only store is an explicitly supplied throwaway keychain.
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "Keychain check failed at line %d\n", __LINE__); return NO; } } while (0)
static BOOL exercise(NSUserDefaults *prefs, SecKeychainRef store, uint8_t *randomValue, size_t count) {
    MWAutoUnlock *(^reload)(void) = ^{ return [[MWAutoUnlock alloc] initWithDefaults:prefs keychain:store]; };
    NSString *binding = [[NSMutableData dataWithLength:32] base64EncodedStringWithOptions:0];
    NSString *other = [binding stringByReplacingCharactersInRange:NSMakeRange(0, 1) withString:@"B"];
    __block int calls = 0;
    BOOL (^submit)(const MWLoginStroke *, size_t) = ^BOOL(const MWLoginStroke *keys, size_t length) {
        calls++;
        MWLoginStroke expected[MWPasswordLimit];
        if (count != length || !MWLoginStrokes(randomValue, count, expected))
            return NO;
        for (size_t i = 0; i < count; i++)
            if (keys[i].code != expected[i].code || keys[i].flags != expected[i].flags)
                return NO;
        return YES;
    };
    MWAutoUnlock *option = reload();
    CHECK(!option.enrolled && !option.enabled && ![option attempt:binding submit:submit]);
    CHECK(![option enroll:binding bytes:randomValue count:0]);
    CHECK([option enroll:binding bytes:randomValue count:count]);
    CHECK(![option enroll:other bytes:randomValue count:count]);
    option = reload();
    CHECK(option.enrolled && option.enabled && [option matches:binding]);
    CHECK(![option attempt:nil submit:submit] && ![option attempt:other submit:submit] && !calls);
    CHECK([option attempt:binding submit:submit] && calls == 1);
    CHECK(!reload().enabled && ![option attempt:binding submit:submit]);
    [option confirmed];
    CHECK(reload().enabled);
    NSDictionary *saved = [prefs dictionaryForKey:@"LocalAutoUnlockV1"];
    CHECK(saved.count == 3 && [saved[@"account"] hasPrefix:binding]);
    NSMutableDictionary *moved = [saved mutableCopy];
    moved[@"store"] = [NSMutableData dataWithLength:32];
    [prefs setObject:moved forKey:@"LocalAutoUnlockV1"];
    CHECK(![reload() remove] && reload().enrolled && !reload().enabled);
    [prefs setObject:saved forKey:@"LocalAutoUnlockV1"];
    CHECK([option attempt:binding submit:submit] && calls == 2);
    option = reload(); // Dropped session, even a late success cannot re-enable it.
    [option confirmed];
    CHECK(!option.enabled && ![option attempt:binding submit:submit]);
    CHECK([option remove] && !reload().enrolled);
    [prefs setObject:saved forKey:@"LocalAutoUnlockV1"];
    option = reload();
    CHECK(![option attempt:binding submit:submit] && calls == 2); // item really deleted
    CHECK([option remove]);
    CHECK([option enroll:binding bytes:randomValue count:count]);
    CHECK(SecKeychainLock(store) == errSecSuccess);
    CHECK(![option attempt:binding submit:submit] && calls == 2);
    CHECK(![option remove] && !reload().enabled);
    return YES;
}

static BOOL temporaryKeychain(void) {
    NSString *suite = NSUUID.UUID.UUIDString;
    NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
    NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:suite]];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO
            attributes:@{NSFilePosixPermissions:@0700} error:nil]);
    NSURL *url = [folder URLByAppendingPathComponent:@"fixture.keychain"];
    uint8_t master[32], value[32];
    arc4random_buf(master, sizeof master);
    for (size_t i = 0; i < sizeof value; i++)
        value[i] = 32 + arc4random_uniform(95);
    SecKeychainRef store = NULL;
    OSStatus result = SecKeychainCreate(url.fileSystemRepresentation, sizeof master, master, false, NULL, &store);
    BOOL ok = NO;
    @try {
        if (!result && store)
            ok = exercise(prefs, store, value, sizeof value);
        else
            fprintf(stderr, "Temporary keychain unavailable (%d)\n", (int)result);
    } @finally {
        if (store) {
            SecKeychainUnlock(store, sizeof master, master, true);
            OSStatus removed = SecKeychainDelete(store);
            CFRelease(store);
            ok = ok && !removed;
        }
        MWClearBytes(master, sizeof master);
        MWClearBytes(value, sizeof value);
        [prefs removePersistentDomainForName:suite];
        BOOL clean = [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
        ok = ok && clean;
    }
    return ok;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        mapping();
        puts("OK: printable ANSI keys and rejection of unsupported input.");
        if (argc == 2 && !strcmp(argv[1], "--temporary-keychain")) {
            if (!temporaryKeychain())
                return 1;
            puts("OK: isolated Keychain save, rebinding rejection, one shot, lock, deletion and cleanup.");
        }
    }
}
