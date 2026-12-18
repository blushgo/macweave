#import "AutoUnlock.h"
#import "Devices.h"
#import "Preferences.h"
#include <assert.h>

// In-memory domains only. No application preferences, network, or keychain operations.
@interface FixtureDefaults : NSObject
@end
@implementation FixtureDefaults {
    NSMutableDictionary *values;
}
- (instancetype)init {
    if ((self = [super init]))
        values = [NSMutableDictionary dictionary];
    return self;
}
- (void)setObject:(id)value forKey:(NSString *)key {
    values[key] = value;
}
- (void)setBool:(BOOL)value forKey:(NSString *)key {
    values[key] = @(value);
}
- (BOOL)boolForKey:(NSString *)key {
    return [values[key] boolValue];
}
- (id)objectForKey:(NSString *)key {
    return values[key];
}
- (NSDictionary *)dictionaryForKey:(NSString *)key {
    return values[key];
}
- (void)removeObjectForKey:(NSString *)key {
    [values removeObjectForKey:key];
}
- (void)removePersistentDomainForName:(NSString *)name {
    assert([name hasPrefix:@"io.github.blushgo.macweave.client.device."]);
    [values removeAllObjects];
}
@end

static NSURL *folder, *oldURL, *url;
static NSUserDefaults *legacy;
static NSMutableDictionary *domains;
static MWDeviceStore *openStore(void) {
    return [[MWDeviceStore alloc] initWithDirectory:folder
                                     legacyDefaults:legacy
                              defaultsForIdentifier:^NSUserDefaults *(NSString *identifier) {
                                  if (!domains[identifier])
                                      domains[identifier] = [FixtureDefaults new];
                                  return domains[identifier];
                              }];
}
static MWEndpoint *target(NSString *address) {
    return [[MWEndpoint alloc] initWithUser:@"guest" source:@"192.0.2.1" address:address];
}
static MWAutoUnlock *option(MWDevice *device) {
    return [[MWAutoUnlock alloc] initWithDefaults:device.unlockDefaults keychain:NULL];
}
static void migration(void) {
    MWEndpoint *old = target(@"192.0.2.2");
    assert([old writeToURL:oldURL error:nil]);
    NSData *original = [NSData dataWithContentsOfURL:oldURL];
    NSString *binding = [[NSMutableData dataWithLength:32] base64EncodedStringWithOptions:0];
    NSDictionary *record = @{
        @"account" : [binding stringByAppendingFormat:@".%@", NSUUID.UUID.UUIDString],
        @"store" : [NSMutableData dataWithLength:32],
        @"enabled" : @YES
    };
    [legacy setObject:record forKey:@"LocalAutoUnlockV1"];
    [legacy setBool:YES forKey:@"DisableWindowSync"];
    [legacy setBool:YES forKey:MWManualDesktop];
    [legacy setBool:YES forKey:@"Unrelated"];
    NSDictionary *profile = @{@"fps" : @30, @"edge" : @1920, @"quality" : @"detail"};
    [legacy setObject:profile forKey:MWVideoPreference];

    MWDeviceStore *store = openStore();
    MWDevice *a = store.defaultDevice;
    assert(!store.readOnly && store.devices.count == 1 && [a.name isEqual:old.user.capitalizedString]);
    assert([a.endpoint.sshArguments isEqual:old.sshArguments] && [store device:a.identifier] == a);
    assert(a.defaults != legacy && [a.defaults boolForKey:@"DisableWindowSync"]);
    assert(![a.defaults boolForKey:MWManualLaunch] && [a.defaults boolForKey:MWManualDesktop]);
    assert([[a.defaults dictionaryForKey:MWVideoPreference] isEqual:profile]);
    assert(![a.defaults objectForKey:@"Unrelated"] && ![a.defaults objectForKey:@"LocalAutoUnlockV1"]);
    assert(a.unlockDefaults == legacy && [option(a) matches:binding]);
    [a.defaults setBool:YES forKey:@"LockOnExplicitDisconnect"];
    assert([store save:a name:@"  演示 Mac  " endpoint:old error:nil] == a && [a.name isEqual:@"演示 Mac"]);
    assert(![a.defaults boolForKey:MWManualLaunch] && [a.defaults boolForKey:@"LockOnExplicitDisconnect"]);
    MWEndpoint *other = target(@"192.0.2.3");
    MWDevice *b = [store save:nil name:a.name endpoint:other error:nil];
    assert(b && [b.name isEqual:a.name] && ![a.identifier isEqual:b.identifier]);
    assert(b.defaults == b.unlockDefaults && b.defaults != a.defaults && b.defaults != legacy);
    assert(!option(b).enrolled && [b.defaults boolForKey:MWManualLaunch]);
    assert(![b.defaults boolForKey:@"DisableWindowSync"] && ![b.defaults objectForKey:MWVideoPreference]);
    assert([store makeDefault:b] && [store toggleFavorite:b]);
    [legacy setBool:NO forKey:@"DisableWindowSync"];
    [a.defaults setBool:YES forKey:MWReverseScroll];
    assert(![b.defaults boolForKey:MWReverseScroll] && ![legacy boolForKey:MWReverseScroll]);
    store = openStore();
    a = [store device:a.identifier];
    b = [store device:b.identifier];
    assert(store.devices.count == 2 && store.defaultDevice == b && store.devices.firstObject == b);
    assert([a.defaults boolForKey:@"DisableWindowSync"] && [a.defaults boolForKey:MWReverseScroll]);
    assert([option(a) matches:binding] && !option(b).enrolled && b.favorite);
    NSString *second = [binding stringByReplacingCharactersInRange:NSMakeRange(0, 1) withString:@"B"];
    NSDictionary *independent = @{
        @"account" : [second stringByAppendingFormat:@".%@", NSUUID.UUID.UUIDString],
        @"store" : [NSMutableData dataWithLength:32],
        @"enabled" : @YES
    };
    [b.unlockDefaults setObject:independent forKey:@"LocalAutoUnlockV1"];
    assert(![option(a) matches:second] && [option(b) matches:second] && ![option(b) matches:binding]);
    assert(![store remove:b] && ![store save:b name:b.name endpoint:target(@"192.0.2.6") error:nil]);
    [b.unlockDefaults removeObjectForKey:@"LocalAutoUnlockV1"];
    assert([option(a) matches:binding] && !option(b).enrolled);
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    assert([root[@"LegacyUnlock"] isEqual:a.identifier] && [root[@"Devices"][0] count] == 6);

    MWEndpoint *rerouted = [[MWEndpoint alloc] initWithUser:old.user source:@"192.0.2.9" address:old.address];
    NSError *error = nil;
    assert(![store save:nil name:@"重复" endpoint:rerouted error:&error] && error.localizedDescription.length);
    assert(![store save:b name:@"重复" endpoint:old error:nil]);
    assert(![store save:a name:@"修改" endpoint:rerouted error:nil] && ![store remove:a]);
    NSMutableDictionary *paused = record.mutableCopy;
    paused[@"enabled"] = @NO;
    [legacy setObject:paused forKey:@"LocalAutoUnlockV1"];
    assert(option(a).enrolled && !option(a).enabled && ![store remove:a]);
    [legacy removeObjectForKey:@"LocalAutoUnlockV1"];
    assert([store save:a name:a.name endpoint:rerouted error:nil] == a);
    assert(![a.defaults boolForKey:MWManualLaunch] && [a.defaults boolForKey:@"LockOnExplicitDisconnect"]);
    [legacy setObject:record forKey:@"LocalAutoUnlockV1"];
    assert(a.unlockDefaults == a.defaults && !option(a).enrolled);
    assert(!option([openStore() device:a.identifier]).enrolled);
    assert([store remove:b] && store.defaultDevice == a && ![b.defaults objectForKey:MWManualLaunch]);

    MWEndpoint *account = [[MWEndpoint alloc] initWithUser:@"other"
                                                    source:rerouted.source
                                                   address:rerouted.address];
    MWEndpoint *remote = [[MWEndpoint alloc] initWithUser:account.user source:account.source address:@"192.0.2.7"];
    for (MWEndpoint *changed in @[ account, remote ]) {
        [a.defaults setBool:NO forKey:MWManualLaunch];
        [a.defaults setBool:YES forKey:@"LockOnExplicitDisconnect"];
        assert([store save:a name:a.name endpoint:changed error:nil] == a);
        MWDevice *saved = openStore().defaultDevice;
        assert([saved.identifier isEqual:a.identifier] &&
               [saved.endpoint.sshArguments isEqual:changed.sshArguments]);
        assert([saved.defaults boolForKey:MWManualLaunch] &&
               ![saved.defaults boolForKey:@"LockOnExplicitDisconnect"]);
        assert([[saved.defaults dictionaryForKey:MWVideoPreference] isEqual:profile]);
    }
    assert([store remove:a] && !store.defaultDevice && !openStore().devices.count);
    assert([[NSData dataWithContentsOfURL:oldURL] isEqual:original]);
    assert([[legacy dictionaryForKey:@"LocalAutoUnlockV1"] isEqual:record]);
    MWDevice *fresh = [openStore() save:nil name:@"重新添加" endpoint:old error:nil];
    assert(fresh && ![fresh.identifier isEqual:a.identifier] && !option(fresh).enrolled);
}

static void ordering(void) {
    MWDeviceStore *store = openStore();
    MWDevice *a = store.defaultDevice;
    MWDevice *b = [store save:nil name:@"B" endpoint:target(@"192.0.2.3") error:nil];
    MWDevice *c = [store save:nil name:@"C" endpoint:target(@"192.0.2.4") error:nil];
    MWDevice *d = [store save:nil name:@"D" endpoint:target(@"192.0.2.5") error:nil];
    assert([store toggleFavorite:c] && [store toggleFavorite:b]);
    assert(![store move:b by:1] && ![store move:a by:-1] && ![store move:c by:-1]);
    assert(![store move:a by:NSIntegerMax] && ![store move:a by:NSIntegerMin]);
    assert([store move:c by:1] && [store move:d by:-1] && [store makeDefault:d]);
    assert(([store.devices isEqual:@[ b, c, d, a ]]));
    MWDeviceStore *reloaded = openStore();
    assert([[reloaded.devices valueForKey:@"identifier"] isEqual:[store.devices valueForKey:@"identifier"]]);
    assert([reloaded.defaultDevice.identifier isEqual:d.identifier]);
    assert(![reloaded remove:d] && ![reloaded makeDefault:d]);
    assert(![reloaded save:d name:@"stale" endpoint:d.endpoint error:nil]);
    assert([store toggleFavorite:b] && ([store.devices isEqual:@[ c, b, d, a ]]));
    assert(![reloaded toggleFavorite:reloaded.defaultDevice] && reloaded.readOnly);
    assert(!reloaded.defaultDevice.favorite);
}

static void malformed(void) {
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    NSArray *rows = root[@"Devices"];
    MWDeviceStore *previous = openStore();
    MWDevice *original = previous.defaultDevice;
    NSString *name = original.name;
    MWEndpoint *endpoint = original.endpoint;
    [original.defaults setBool:NO forKey:MWManualLaunch];
    [original.defaults setBool:YES forKey:@"LockOnExplicitDisconnect"];
    // An edit made against a replaced file leaves both the file and the live device untouched.
    assert([@[] writeToURL:url error:nil]);
    assert(![previous save:original name:@"Changed" endpoint:target(@"192.0.2.7") error:nil]);
    assert(previous.readOnly && [name isEqual:original.name] && endpoint == original.endpoint);
    assert(![original.defaults boolForKey:MWManualLaunch] &&
           [original.defaults boolForKey:@"LockOnExplicitDisconnect"]);
    assert(![previous remove:original] && openStore().readOnly);
    NSMutableDictionary * (^change)(NSDictionary *, NSString *, id) =
        ^(NSDictionary *source, NSString *key, id value) {
            NSMutableDictionary *updated = source.mutableCopy;
            updated[key] = value;
            return updated;
        };
    for (NSDictionary *bad in @[
             @{}, change(root, @"Version", @2), change(root, @"Version", @YES),
             change(root, @"Devices", @"invalid"), change(root, @"Default", @"missing"),
             change(root, @"LegacyUnlock", @"missing"), change(root, @"Devices", @[ rows[0], rows[0] ]),
             change(root, @"Devices",
                    @[ rows[0], change(rows[1], @"Identifier", rows[0][@"Identifier"]), rows[2] ]),
             change(root, @"Devices", @[ rows[0], change(rows[1], @"Address", rows[0][@"Address"]), rows[2] ]),
             change(root, @"Devices", @[ rows[0], change(rows[1], @"User", @"-bad"), rows[2] ]),
             change(root, @"Devices", @[ rows[0], change(rows[1], @"Name", @"\n"), rows[2] ]),
             change(root, @"Devices", @[ rows[0], change(rows[1], @"Identifier", @"../"), rows[2] ]),
             change(root, @"Devices", @[ rows[1], rows[0], rows[2] ]),
             change(root, @"Devices", @[ rows[0], change(rows[1], @"Favorite", @1), rows[2] ])
         ]) {
        assert([bad writeToURL:url error:nil]);
        MWDeviceStore *store = openStore();
        assert(store.readOnly && !store.devices.count && !store.defaultDevice);
        assert(![store save:nil name:@"A" endpoint:target(@"192.0.2.4") error:nil]);
        assert([[NSDictionary dictionaryWithContentsOfURL:url error:nil] isEqual:bad]);
    }
    NSData *corrupt = [@"truncated" dataUsingEncoding:NSUTF8StringEncoding];
    assert([corrupt writeToURL:url atomically:YES]);
    MWDeviceStore *store = openStore();
    assert(store.readOnly && !store.defaultDevice && [[NSData dataWithContentsOfURL:url] isEqual:corrupt]);
}

int main(void) {
    @autoreleasepool {
        folder =
            [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        oldURL = [folder URLByAppendingPathComponent:@"Endpoint.plist"];
        url = [folder URLByAppendingPathComponent:@"Devices.plist"];
        legacy = (id)[FixtureDefaults new];
        domains = [NSMutableDictionary dictionary];
        assert(!openStore().readOnly && !openStore().devices.count);
        assert([NSFileManager.defaultManager createDirectoryAtURL:folder
                                      withIntermediateDirectories:NO
                                                       attributes:@{
                                                           NSFilePosixPermissions : @0700
                                                       }
                                                            error:nil]);
        assert([@{@"User" : @"-bad"} writeToURL:oldURL error:nil]);
        assert(!openStore().defaultDevice && ![NSFileManager.defaultManager fileExistsAtPath:url.path]);
        for (id name in @[
                 @"", @"  ", @"a\nb", @"a\0b", @23,
                 [@"a" stringByPaddingToLength:65 withString:@"a" startingAtIndex:0]
             ])
            assert(!MWDeviceName(name));
        migration();
        ordering();
        malformed();
        assert([NSFileManager.defaultManager removeItemAtURL:folder error:nil]);
        puts("OK: device migration, isolated preferences and enrollment, ordering, safe edits and corrupt files.");
    }
}
