#import "Devices.h"
#import "AutoUnlock.h"
#import "Preferences.h"

NSString *MWDeviceName(NSString *value) {
    if (![value isKindOfClass:NSString.class])
        return nil;
    NSString *name = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length || name.length > 64 ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [name rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return nil;
    return name;
}

static NSString *domain(NSString *identifier) {
    return [@"io.github.blushgo.macweave.client.device." stringByAppendingString:identifier];
}

static BOOL missingFile(NSError *error) {
    return [error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
}

static BOOL sameTarget(MWEndpoint *a, MWEndpoint *b) {
    // A second route to the same login would contend for the same Host session.
    return [a.user isEqual:b.user] && [a.address isEqual:b.address];
}

static BOOL enrolled(MWDevice *device) {
    // Checks only the local registration, including a paused one. Never reads a keychain item.
    return [[MWAutoUnlock alloc] initWithDefaults:device.unlockDefaults keychain:NULL].enrolled;
}

static MWDevice *reject(NSError **error, NSString *message) {
    if (error)
        *error = [NSError errorWithDomain:@"MacWeave.Devices"
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey : message}];
    return nil;
}

@interface MWDevice ()
@property(nonatomic, copy) NSString *name;
@property(nonatomic) MWEndpoint *endpoint;
@property(nonatomic) BOOL favorite;
@property(nonatomic) NSUserDefaults *unlockDefaults;
@end

@implementation MWDevice
- (instancetype)initWithIdentifier:(NSString *)identifier defaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _defaults = _unlockDefaults = defaults;
    }
    return self;
}
@end

@implementation MWDeviceStore {
    NSURL *url;
    NSUserDefaults *legacy;
    NSUserDefaults * (^preferences)(NSString *);
    NSData *snapshot;
}

- (instancetype)init {
    return [self initWithDirectory:MWEndpoint.settingsURL.URLByDeletingLastPathComponent
                    legacyDefaults:NSUserDefaults.standardUserDefaults
             defaultsForIdentifier:^NSUserDefaults *(NSString *identifier) {
                 return [[NSUserDefaults alloc] initWithSuiteName:domain(identifier)];
             }];
}

- (instancetype)initWithDirectory:(NSURL *)directory
                   legacyDefaults:(NSUserDefaults *)original
            defaultsForIdentifier:(NSUserDefaults * (^)(NSString *))defaults {
    if (!(self = [super init]))
        return nil;
    url = [directory URLByAppendingPathComponent:@"Devices.plist"];
    legacy = original;
    preferences = [defaults copy];
    _devices = @[];
    NSError *error = nil;
    snapshot = [NSData dataWithContentsOfURL:url options:0 error:&error];
    if (snapshot) {
        id root = [NSPropertyListSerialization propertyListWithData:snapshot options:0 format:nil error:nil];
        _readOnly = ![root isKindOfClass:NSDictionary.class] || ![self load:root];
    } else if (!missingFile(error)) {
        _readOnly = YES;
    } else {
        // A saved empty list means the user deleted their last device. Never re-import it.
        MWEndpoint *old = [MWEndpoint readFromURL:[directory URLByAppendingPathComponent:@"Endpoint.plist"]];
        if (old)
            _readOnly = ![self add:old name:old.user.capitalizedString importing:YES error:nil];
    }
    return self;
}

- (MWDevice *)device:(NSString *)identifier {
    for (MWDevice *device in _devices)
        if ([device.identifier isEqual:identifier])
            return device;
    return nil;
}

// Validate the entire file before making any entry available for automatic connection.
- (BOOL)load:(NSDictionary *)root {
    NSArray *rows = root[@"Devices"];
    NSString *selected = root[@"Default"], *imported = root[@"LegacyUnlock"];
    if (root.count != (imported ? 4 : 3) || ![root[@"Version"] isEqual:@1] ||
        CFGetTypeID((__bridge CFTypeRef)root[@"Version"]) == CFBooleanGetTypeID() ||
        ![rows isKindOfClass:NSArray.class] || ![selected isKindOfClass:NSString.class])
        return NO;
    NSMutableArray<MWDevice *> *devices = [NSMutableArray array];
    MWDevice *primary = nil;
    BOOL foundLegacy = NO;
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || row.count != 6)
            return NO;
        NSString *identifier = row[@"Identifier"], *name = row[@"Name"];
        NSNumber *favorite = row[@"Favorite"];
        MWEndpoint *endpoint = [[MWEndpoint alloc] initWithUser:row[@"User"]
                                                         source:row[@"Source"]
                                                        address:row[@"Address"]];
        if (![identifier isKindOfClass:NSString.class] || identifier.length != 36 ||
            ![[[NSUUID alloc] initWithUUIDString:identifier].UUIDString isEqual:identifier] ||
            ![MWDeviceName(name) isEqual:name] || !endpoint || !favorite ||
            CFGetTypeID((__bridge CFTypeRef)favorite) != CFBooleanGetTypeID() ||
            (favorite.boolValue && devices.count && !devices.lastObject.favorite))
            return NO;
        for (MWDevice *other in devices)
            if ([other.identifier isEqual:identifier] || sameTarget(other.endpoint, endpoint))
                return NO;
        NSUserDefaults *defaults = preferences(identifier);
        if (!defaults || defaults == legacy)
            return NO;
        MWDevice *device = [[MWDevice alloc] initWithIdentifier:identifier defaults:defaults];
        device.name = name;
        device.endpoint = endpoint;
        device.favorite = favorite.boolValue;
        if ([identifier isEqual:selected])
            primary = device;
        if ([identifier isEqual:imported]) {
            device.unlockDefaults = legacy;
            foundLegacy = YES;
        }
        [devices addObject:device];
    }
    if ((devices.count ? !primary : selected.length != 0) || (imported && !foundLegacy))
        return NO;
    _devices = devices.copy;
    _defaultDevice = primary;
    return YES;
}

- (BOOL)persist:(NSArray<MWDevice *> *)devices primary:(MWDevice *)primary error:(NSError **)error {
    if (_readOnly)
        return NO;
    NSError *readError = nil;
    NSData *current = [NSData dataWithContentsOfURL:url options:0 error:&readError];
    if (snapshot ? ![snapshot isEqual:current] : !missingFile(readError)) {
        _readOnly = YES;
        reject(error, @"设备列表已在其他位置修改或无法读取，请重新打开 MacWeave。");
        return NO;
    }
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableDictionary *root =
        [@{@"Version" : @1, @"Devices" : rows, @"Default" : primary.identifier ?: @""} mutableCopy];
    for (MWDevice *device in devices) {
        MWEndpoint *endpoint = device.endpoint;
        [rows addObject:@{
            @"Identifier" : device.identifier,
            @"Name" : device.name,
            @"Favorite" : @(device.favorite),
            @"User" : endpoint.user,
            @"Source" : endpoint.source,
            @"Address" : endpoint.address
        }];
        if (device.unlockDefaults == legacy)
            root[@"LegacyUnlock"] = device.identifier;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:root
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data ||
        ![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                withIntermediateDirectories:YES
                                                 attributes:@{NSFilePosixPermissions : @0700}
                                                      error:error] ||
        ![data writeToURL:url options:NSDataWritingAtomic error:error])
        return NO;
    snapshot = data;
    _devices = devices.copy;
    _defaultDevice = primary;
    return YES;
}

- (MWDevice *)add:(MWEndpoint *)endpoint name:(NSString *)name importing:(BOOL)importing error:(NSError **)error {
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSUserDefaults *defaults = preferences(identifier);
    if (!defaults || defaults == legacy)
        return reject(error, @"无法创建独立的设备偏好设置。");
    MWDevice *device = [[MWDevice alloc] initWithIdentifier:identifier defaults:defaults];
    device.endpoint = endpoint;
    device.name = name;
    if (importing) {
        // Allowlist ordinary preferences. Never copy the registration or query the keychain.
        device.unlockDefaults = legacy;
        for (NSString *key in @[
                 MWManualLaunch, MWManualDesktop, MWDesktopWindowed, MWKeepLanguage, MWKeepShortcuts,
                 MWReverseScroll, MWDisableWindowSync, MWHideRemoteApps
             ])
            [defaults setBool:[legacy boolForKey:key] forKey:key];
        NSDictionary *video = [legacy dictionaryForKey:MWVideoPreference];
        if (MWValidVideoProfile(video))
            [defaults setObject:video forKey:MWVideoPreference];
    } else {
        [defaults setBool:YES forKey:MWManualLaunch];
    }
    if (![self persist:[_devices arrayByAddingObject:device] primary:_defaultDevice ?: device error:error]) {
        [defaults removePersistentDomainForName:domain(identifier)];
        return nil;
    }
    return device;
}

- (MWDevice *)save:(MWDevice *)existing
              name:(NSString *)name
          endpoint:(MWEndpoint *)endpoint
             error:(NSError **)error {
    if (_readOnly || (existing && ![_devices containsObject:existing]))
        return reject(error, @"无法更新设备列表，请检查本机配置。");
    name = MWDeviceName(name);
    if (!name || ![endpoint isKindOfClass:MWEndpoint.class])
        return reject(error, @"请填写有效的连接信息和 1 至 64 个字符的设备名称。");
    for (MWDevice *other in _devices)
        if (other != existing && sameTarget(other.endpoint, endpoint))
            return reject(error, @"此远程用户名和地址已在设备列表中。");
    if (!existing)
        return [self add:endpoint name:name importing:NO error:error];
    MWEndpoint *old = existing.endpoint;
    NSString *oldName = existing.name;
    NSUserDefaults *oldUnlock = existing.unlockDefaults;
    BOOL newLogin = !sameTarget(old, endpoint);
    if (newLogin || ![old.source isEqual:endpoint.source]) {
        if (enrolled(existing))
            return reject(error, @"请先关闭此设备的自动解锁并删除已保存的密码。");
        existing.unlockDefaults = existing.defaults;
    }
    existing.name = name;
    existing.endpoint = endpoint;
    if (![self persist:_devices primary:_defaultDevice error:error]) {
        existing.name = oldName;
        existing.endpoint = old;
        existing.unlockDefaults = oldUnlock;
        return nil;
    }
    // Only a committed change of account or remote Mac revokes these opt-ins.
    if (newLogin) {
        [existing.defaults setBool:YES forKey:MWManualLaunch];
        [existing.defaults setBool:NO forKey:MWLockWhenClosing];
    }
    return existing;
}

- (BOOL)remove:(MWDevice *)device {
    if (![_devices containsObject:device] || enrolled(device))
        return NO;
    NSMutableArray *devices = _devices.mutableCopy;
    [devices removeObject:device];
    MWDevice *primary = device == _defaultDevice ? devices.firstObject : _defaultDevice;
    if (![self persist:devices primary:primary error:nil])
        return NO;
    [device.defaults removePersistentDomainForName:domain(device.identifier)];
    return YES;
}

- (BOOL)makeDefault:(MWDevice *)device {
    return [_devices containsObject:device] && [self persist:_devices primary:device error:nil];
}

- (BOOL)toggleFavorite:(MWDevice *)device {
    if (![_devices containsObject:device])
        return NO;
    NSMutableArray<MWDevice *> *devices = _devices.mutableCopy;
    [devices removeObject:device];
    NSUInteger index = 0;
    while (index < devices.count && devices[index].favorite)
        index++;
    [devices insertObject:device atIndex:index];
    device.favorite = !device.favorite;
    if ([self persist:devices primary:_defaultDevice error:nil])
        return YES;
    device.favorite = !device.favorite;
    return NO;
}

- (BOOL)move:(MWDevice *)device by:(NSInteger)offset {
    NSInteger from = [_devices indexOfObject:device];
    if (from == NSNotFound || !offset || offset < -from || offset >= (NSInteger)_devices.count - from ||
        _devices[from + offset].favorite != device.favorite)
        return NO;
    NSMutableArray *devices = _devices.mutableCopy;
    [devices removeObjectAtIndex:from];
    [devices insertObject:device atIndex:from + offset];
    return [self persist:devices primary:_defaultDevice error:nil];
}
@end
