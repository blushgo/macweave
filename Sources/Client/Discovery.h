#pragma once
#import <Foundation/Foundation.h>

// Snapshot of one IPv4 address. A zero netmask marks a non-direct interface.
@interface MWLocalNetwork : NSObject
@property(nonatomic, readonly, copy) NSString *source;
@property(nonatomic, readonly, copy) NSString *label;
@property(nonatomic, readonly) BOOL thunderbolt;
@property(nonatomic, readonly) uint32_t netmask; // Host byte order.
+ (NSArray<MWLocalNetwork *> *)current;
- (instancetype)initWithSource:(NSString *)source
                       netmask:(uint32_t)netmask
                     interface:(NSString *)device
                          type:(NSString *)type
                   displayName:(NSString *)displayName;
@end

NSString *MWNetworkLabel(NSString *source);
MWLocalNetwork *MWPreferredNetwork(NSString *address, NSArray<MWLocalNetwork *> *networks);

// Bonjour names and addresses are untrusted suggestions, never SSH identities.
@interface MWNearbyDevice : NSObject
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly, copy) NSString *address;
@property(nonatomic, readonly) MWLocalNetwork *network;
+ (NSArray<MWNearbyDevice *> *)candidates:(NSDictionary<NSString *, NSArray<NSData *> *> *)services
                                networks:(NSArray<MWLocalNetwork *> *)networks;
@end
