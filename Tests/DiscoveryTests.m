// Synthetic interface snapshots and Bonjour records only. No settings, discovery or SSH.
#import "DeviceEditor.h"
#import "Discovery.h"
#import <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <assert.h>

static MWLocalNetwork *network(NSString *source, uint32_t mask, NSString *device, NSString *name) {
    CFStringRef type = [device isEqual:@"en0"] ? kSCNetworkInterfaceTypeIEEE80211 : kSCNetworkInterfaceTypeEthernet;
    return [[MWLocalNetwork alloc] initWithSource:source netmask:mask interface:device
                                             type:(__bridge NSString *)type displayName:name];
}

static NSData *record(NSString *address, uint16_t port) {
    struct sockaddr_in socket = {.sin_len = sizeof socket, .sin_family = AF_INET, .sin_port = htons(port)};
    assert(inet_pton(AF_INET, address.UTF8String, &socket.sin_addr) == 1);
    return [NSData dataWithBytes:&socket length:sizeof socket];
}

static void testNetworks(NSArray<MWLocalNetwork *> *links) {
    MWLocalNetwork *wifi = links[0], *bridge = links[1];
    assert([wifi.label isEqual:@"Wi-Fi"] && [bridge.label isEqual:@"雷雳网桥"]);
    assert(MWPreferredNetwork(@"192.0.2.7", links) == wifi);
    assert(MWPreferredNetwork(@"169.254.7.9", links) == bridge);
    for (NSString *bad in @[@"", @"127.0.0.1", @"192.0.2.0", @"192.0.2.255", @"192.0.2.7\0trailing",
                            @"203.0.113.7", @"host.local", wifi.source, bridge.source])
        assert(!MWPreferredNetwork(bad, links));
    MWLocalNetwork *other = network(@"192.0.2.5", 0xffffff00, @"bridge0", @"Lab");
    assert(!other.thunderbolt && [other.label isEqual:@"网桥 bridge0"]);
    MWLocalNetwork *direct = network(@"192.0.2.6", 0xffffff00, @"bridge3", @"雷雳网桥");
    assert(MWPreferredNetwork(@"192.0.2.7", @[wifi, direct]) == direct);
    assert(MWPreferredNetwork(@"192.0.2.7", @[direct, wifi]) == direct);
    assert(!MWPreferredNetwork(direct.source, @[wifi, direct]));
    MWLocalNetwork *specific = network(@"192.0.2.9", 0xfffffff0, @"en0", @"Wi-Fi");
    assert(MWPreferredNetwork(@"192.0.2.7", @[direct, specific]) == specific);
    for (NSNumber *mask in @[@0, @0xff00ff00, @0xffffffff]) {
        MWLocalNetwork *invalid = network(@"192.0.2.3", mask.unsignedIntValue, @"en1", @"Ethernet");
        assert(!MWPreferredNetwork(@"192.0.2.7", @[invalid]));
    }
    MWLocalNetwork *pair = network(@"192.0.2.10", 0xfffffffe, @"en1", @"Ethernet");
    assert(MWPreferredNetwork(@"192.0.2.11", @[pair]) == pair);
    assert(!network(@"127.0.0.1", 0xff000000, @"lo0", @"Loopback"));
}

static NSArray<MWNearbyDevice *> *testRecords(NSArray<MWLocalNetwork *> *links) {
    NSData *wifi = record(@"192.0.2.7", 22);
    struct sockaddr_in6 ipv6 = {.sin6_family = AF_INET6, .sin6_port = htons(22)};
    NSDictionary *services = @{
        @"Mini" : @[wifi, record(@"169.254.7.9", 22), wifi],
        @"Other" : @[wifi],
        @"Bad\nName" : @[record(@"192.0.2.20", 22)],
        @"Invalid" : @[NSData.data, [NSData dataWithBytes:&ipv6 length:sizeof ipv6],
                       record(@"192.0.2.8", 2222), record(links[0].source, 22), record(@"203.0.113.1", 22)]
    };
    NSArray<MWNearbyDevice *> *peers = [MWNearbyDevice candidates:services networks:links];
    assert(peers.count == 2 && [peers[0].name isEqual:@"Mini"] && [peers[1].name isEqual:@"Mini"]);
    assert([peers[0].address isEqual:@"169.254.7.9"] && peers[0].network == links[1]);
    assert([peers[1].address isEqual:@"192.0.2.7"] && peers[1].network == links[0]);
    assert(![MWNearbyDevice candidates:services networks:@[]].count);
    return peers;
}

// Exercise an offscreen editor without starting a modal session or a real service browser.
@interface MWDeviceEditor : NSPanel <NSTextFieldDelegate>
- (instancetype)initWithName:(NSString *)name current:(MWEndpoint *)current networks:(NSArray *(^)(void))networks;
- (void)setCandidates:(NSArray *)peers empty:(NSString *)empty;
- (void)choose:(id)sender;
- (void)chooseAutomatic:(id)sender;
- (NSDictionary *)draft;
@end

static id control(NSView *root, NSString *label) {
    if ([root isKindOfClass:NSControl.class] && [root.accessibilityLabel isEqual:label])
        return root;
    for (NSView *child in root.subviews) {
        id found = control(child, label);
        if (found)
            return found;
    }
    return nil;
}

static void change(MWDeviceEditor *editor, NSTextField *field, NSString *value) {
    [editor makeFirstResponder:nil];
    field.stringValue = value;
    [editor controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
}

static void testEditor(NSArray *links, NSArray *peers) {
    NSArray *(^local)(void) = ^{ return links; };
    MWDeviceEditor *editor = [[MWDeviceEditor alloc] initWithName:nil current:nil networks:local];
    NSTextField *source = control(editor.contentView, @"本机 IPv4");
    NSTextField *remote = control(editor.contentView, @"远程 IPv4");
    NSTextField *name = control(editor.contentView, @"设备名称");
    NSTextField *user = control(editor.contentView, @"远程用户名");
    NSPopUpButton *nearby = control(editor.contentView, @"附近的 SSH 设备");
    assert(source && source.hidden && remote && user && name && nearby && !nearby.enabled);
    assert(NSHeight(editor.frame) <= 650);
    for (NSView *field in @[source, remote, name, user, nearby])
        assert(NSContainsRect(field.superview.bounds, field.frame));
    change(editor, remote, @"192.0.2.7");
    assert([source.stringValue isEqual:@"192.0.2.1"] && source.hidden);
    change(editor, user, @"studio");
    assert([[editor draft][@"name"] isEqual:@"studio@192.0.2.7"]);
    [editor setCandidates:peers empty:@""];
    assert(nearby.enabled && !name.stringValue.length && [remote.stringValue isEqual:@"192.0.2.7"]);
    [nearby selectItemAtIndex:1];
    [editor choose:nil];
    assert([name.stringValue isEqual:@"Mini"] && [source.stringValue isEqual:@"169.254.3.1"]);
    change(editor, remote, @"203.0.113.8");
    assert(!source.hidden && !source.stringValue.length && ![editor draft]);
    change(editor, source, @"203.0.113.9");
    change(editor, remote, @"192.0.2.8");
    MWEndpoint *saved = [editor draft][@"endpoint"];
    assert([saved.source isEqual:@"203.0.113.9"] && [saved.address isEqual:@"192.0.2.8"]);
    change(editor, user, @"-invalid");
    assert(![editor draft]);
    [editor close];

    editor = [[MWDeviceEditor alloc] initWithName:@"Office" current:saved networks:local];
    MWEndpoint *edited = [editor draft][@"endpoint"];
    assert([edited.sshArguments isEqual:saved.sshArguments]);
    nearby = control(editor.contentView, @"附近的 SSH 设备");
    [editor setCandidates:peers empty:@""];
    [nearby selectItemAtIndex:1];
    [editor choose:nil];
    assert([[editor draft][@"name"] isEqual:@"Office"]);
    assert([[[editor draft][@"endpoint"] source] isEqual:saved.source]);
    [editor chooseAutomatic:nil];
    assert([[[editor draft][@"endpoint"] source] isEqual:@"169.254.3.1"]);
    [editor close];
}

int main(void) {
    @autoreleasepool {
        NSArray *links = @[network(@"192.0.2.1", 0xffffff00, @"en0", @"Wi-Fi"),
                           network(@"169.254.3.1", 0xffff0000, @"bridge2", @"Thunderbolt Bridge")];
        testNetworks(links);
        NSArray *peers = testRecords(links);
        puts("OK: direct IPv4 selection, Thunderbolt preference and filtering untrusted Bonjour fixtures.");
        if ([NSProcessInfo.processInfo.environment[@"MW_TEST_APPKIT"] isEqual:@"1"]) {
            [NSApplication sharedApplication];
            for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
                NSApp.appearance = [NSAppearance appearanceNamed:appearance];
                testEditor(links, peers);
            }
            puts("OK: offscreen editor validation, manual fallback, saved addresses and explicit selection.");
        }
        return 0;
    }
}
