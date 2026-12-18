#pragma once
#import "ClientApp.h"
#import "Devices.h"

@interface MWLibrary : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate>
@property(strong) MWDeviceStore *store;
@property(strong) NSMutableDictionary<NSString *, Controller *> *sessions;
@property(strong) NSStatusItem *indicator;
- (void)showRows;
- (void)act:(NSString *)action identifier:(NSString *)identifier;
- (void)fillDevices:(NSMenu *)menu;
@end
