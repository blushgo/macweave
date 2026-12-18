#pragma once
#import "Endpoint.h"

// Returns nil for empty, multiline or overlong names.
NSString *MWDeviceName(NSString *value);

@interface MWDevice : NSObject
@property(nonatomic, readonly, copy) NSString *identifier;
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly) MWEndpoint *endpoint;
@property(nonatomic, readonly) BOOL favorite;
@property(nonatomic, readonly) NSUserDefaults *defaults;
// Only the imported endpoint keeps its existing local enrollment in the original domain.
@property(nonatomic, readonly) NSUserDefaults *unlockDefaults;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface MWDeviceStore : NSObject
@property(nonatomic, readonly, copy) NSArray<MWDevice *> *devices;
@property(nonatomic, readonly) MWDevice *defaultDevice;
@property(nonatomic, readonly) BOOL readOnly;
- (instancetype)init;
// Tests supply a private directory and an isolated domain for each identifier.
- (instancetype)initWithDirectory:(NSURL *)directory
                   legacyDefaults:(NSUserDefaults *)legacy
            defaultsForIdentifier:(NSUserDefaults * (^)(NSString *identifier))defaults;
- (MWDevice *)device:(NSString *)identifier;
- (MWDevice *)save:(MWDevice *)existing
              name:(NSString *)name
          endpoint:(MWEndpoint *)endpoint
             error:(NSError **)error;
- (BOOL)remove:(MWDevice *)device;
- (BOOL)makeDefault:(MWDevice *)device;
- (BOOL)toggleFavorite:(MWDevice *)device;
// Moves within the device's group. Favorites always precede the other devices.
- (BOOL)move:(MWDevice *)device by:(NSInteger)offset;
@end
