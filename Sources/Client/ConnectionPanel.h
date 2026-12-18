#pragma once
#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#import "Endpoint.h"

typedef NS_ENUM(NSInteger, MWHomeMode) {
    MWNeedsEndpoint, MWDisconnected, MWRetrying, MWConnecting, MWLocked, MWCanViewLogin,
    MWDiscovering, MWNoDesktop, MWMirrorsOnly, MWNoWindows, MWDesktopClosed, MWDesktopStarting, MWDesktopOpen
};

@interface MWConnectionPanel : NSWindow
@property(nonatomic, copy) void (^deviceAction)(NSString *action, NSString *identifier);
- (instancetype)initWithTarget:(id)target;
- (void)renderDevices:(NSArray<NSDictionary *> *)rows selected:(NSString *)identifier;
- (void)renderPreview:(NSImage *)picture locked:(BOOL)locked;
- (BOOL)presentLoginPreview:(CMSampleBufferRef)sample;
- (void)clearLoginPreview;
- (void)renderDevice:(MWEndpoint *)endpoint
                mode:(MWHomeMode)mode
               state:(NSString *)state
             sharing:(NSString *)sharing
               video:(NSString *)video
             latency:(NSString *)latency
                hint:(NSString *)hint;
@end
