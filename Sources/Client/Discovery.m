#import "Discovery.h"
#import "Devices.h"
#import <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>

static NSString *addressString(struct in_addr ip) {
    char text[INET_ADDRSTRLEN];
    return inet_ntop(AF_INET, &ip, text, sizeof text) ? @(text) : nil;
}

static uint32_t ipv4(NSString *text) {
    struct in_addr ip;
    return inet_pton(AF_INET, text.UTF8String, &ip) == 1 ? ntohl(ip.s_addr) : 0;
}

@implementation MWLocalNetwork
- (instancetype)initWithSource:(NSString *)source
                       netmask:(uint32_t)netmask
                     interface:(NSString *)device
                          type:(NSString *)type
                   displayName:(NSString *)displayName {
    if (!MWValidIPv4(source) || !(self = [super init]))
        return nil;
    _source = [source copy];
    uint32_t hosts = ~netmask;
    _netmask = (hosts & (hosts + 1)) ? 0 : netmask;
    // A software bridge (even bridge0) is not necessarily a Thunderbolt bridge.
    BOOL bridge = [device hasPrefix:@"bridge"];
    _thunderbolt = bridge && ([displayName localizedCaseInsensitiveContainsString:@"Thunderbolt"] ||
                              [displayName containsString:@"雷雳"] || [displayName containsString:@"雷靂"] ||
                              [displayName containsString:@"雷电"]);
    if (_thunderbolt)
        _label = @"雷雳网桥";
    else if ([type isEqual:(__bridge NSString *)kSCNetworkInterfaceTypeIEEE80211])
        _label = @"Wi-Fi";
    else if (bridge)
        _label = [NSString stringWithFormat:@"网桥 %@", device];
    else if ([type isEqual:(__bridge NSString *)kSCNetworkInterfaceTypeEthernet])
        _label = @"以太网";
    else
        _label = [NSString stringWithFormat:@"网络接口 %@", device];
    return self;
}

+ (NSArray<MWLocalNetwork *> *)current {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0)
        return @[];
    // Network services include virtual bridges that a list of physical ports can miss.
    SCPreferencesRef prefs = SCPreferencesCreate(NULL, CFSTR("MacWeave"), NULL);
    SCNetworkSetRef active = prefs ? SCNetworkSetCopyCurrent(prefs) : NULL;
    NSArray *services = active ? CFBridgingRelease(SCNetworkSetCopyServices(active)) : nil;
    NSMutableArray *networks = [NSMutableArray array];
    for (struct ifaddrs *p = interfaces; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET || !(p->ifa_flags & IFF_UP) ||
            (p->ifa_flags & IFF_LOOPBACK))
            continue;
        NSString *device = @(p->ifa_name), *type = nil, *name = nil;
        for (id entry in services) {
            SCNetworkServiceRef service = (__bridge SCNetworkServiceRef)entry;
            SCNetworkInterfaceRef link = SCNetworkServiceGetInterface(service);
            if (!link || ![device isEqual:(__bridge NSString *)SCNetworkInterfaceGetBSDName(link)])
                continue;
            type = (__bridge NSString *)SCNetworkInterfaceGetInterfaceType(link);
            name = (__bridge NSString *)SCNetworkInterfaceGetLocalizedDisplayName(link);
            NSString *serviceName = (__bridge NSString *)SCNetworkServiceGetName(service);
            if (serviceName.length)
                name = [(name ?: @"") stringByAppendingString:serviceName];
            break;
        }
        NSString *source = addressString(((struct sockaddr_in *)p->ifa_addr)->sin_addr);
        uint32_t mask = 0;
        if ((p->ifa_flags & IFF_RUNNING) && !(p->ifa_flags & IFF_POINTOPOINT) && p->ifa_netmask)
            mask = ntohl(((struct sockaddr_in *)p->ifa_netmask)->sin_addr.s_addr);
        MWLocalNetwork *network = [[self alloc] initWithSource:source netmask:mask interface:device
                                                         type:type displayName:name];
        if (network)
            [networks addObject:network];
    }
    freeifaddrs(interfaces);
    if (active)
        CFRelease(active);
    if (prefs)
        CFRelease(prefs);
    return networks;
}
@end

NSString *MWNetworkLabel(NSString *source) {
    // The home panel refreshes frequently. Never use this display cache to choose a source.
    static NSArray<MWLocalNetwork *> *snapshot;
    static NSTimeInterval expiry;
    @synchronized (MWLocalNetwork.class) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (!snapshot || now >= expiry) {
            snapshot = MWLocalNetwork.current;
            expiry = now + 5;
        }
        for (MWLocalNetwork *network in snapshot)
            if ([network.source isEqual:source])
                return network.label;
    }
    return @"未找到本机接口";
}

MWLocalNetwork *MWPreferredNetwork(NSString *address, NSArray<MWLocalNetwork *> *networks) {
    if (!MWValidIPv4(address))
        return nil;
    uint32_t remote = ipv4(address);
    MWLocalNetwork *best = nil;
    for (MWLocalNetwork *network in networks) {
        if ([network.source isEqual:address])
            return nil; // Discard this Mac, including its other interfaces.
        uint32_t mask = network.netmask, host = remote & ~mask;
        if (!mask || ((remote ^ ipv4(network.source)) & mask))
            continue;
        if (~mask > 1 && (!host || host == ~mask))
            continue;
        // Prefer the most specific direct subnet. Binding an address does not force a route.
        if (!best || mask > best.netmask || (mask == best.netmask && network.thunderbolt && !best.thunderbolt))
            best = network;
    }
    return best;
}

@implementation MWNearbyDevice
+ (NSArray<MWNearbyDevice *> *)candidates:(NSDictionary<NSString *, NSArray<NSData *> *> *)services
                                networks:(NSArray<MWLocalNetwork *> *)networks {
    NSMutableDictionary<NSString *, MWNearbyDevice *> *peers = [NSMutableDictionary dictionary];
    for (NSString *service in [services.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *name = MWDeviceName(service);
        if (!name)
            continue;
        for (NSData *data in services[service]) {
            struct sockaddr_in socket;
            if (data.length < sizeof socket)
                continue;
            [data getBytes:&socket length:sizeof socket];
            if (socket.sin_family != AF_INET || ntohs(socket.sin_port) != 22)
                continue;
            NSString *address = addressString(socket.sin_addr);
            MWLocalNetwork *network = MWPreferredNetwork(address, networks);
            if (!network || peers[address])
                continue;
            MWNearbyDevice *peer = [self new];
            peer->_name = name;
            peer->_address = address;
            peer->_network = network;
            peers[address] = peer;
        }
    }
    return [peers.allValues sortedArrayUsingComparator:^NSComparisonResult(MWNearbyDevice *a, MWNearbyDevice *b) {
        if (a.network.thunderbolt != b.network.thunderbolt)
            return a.network.thunderbolt ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult order = [a.name localizedStandardCompare:b.name];
        return order == NSOrderedSame ? [a.address localizedStandardCompare:b.address] : order;
    }];
}
@end
