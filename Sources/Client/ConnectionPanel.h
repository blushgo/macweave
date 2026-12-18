#pragma once
#import <AppKit/AppKit.h>
#import "Endpoint.h"

typedef NS_ENUM(NSInteger, MWHomeMode) {
    MWNeedsEndpoint, MWDisconnected, MWRetrying, MWConnecting, MWLocked, MWCanViewLogin,
    MWDiscovering, MWNoDesktop, MWMirrorsOnly, MWNoWindows, MWDesktopClosed, MWDesktopStarting, MWDesktopOpen
};

@interface MWConnectionPanel : NSWindow
- (instancetype)initWithTarget:(id)target;
- (void)renderDevice:(MWEndpoint *)endpoint
                mode:(MWHomeMode)mode
               state:(NSString *)state
             sharing:(NSString *)sharing
               video:(NSString *)video
             latency:(NSString *)latency
                hint:(NSString *)hint;
- (MWEndpoint *)editEndpoint:(MWEndpoint *)current;
@end
