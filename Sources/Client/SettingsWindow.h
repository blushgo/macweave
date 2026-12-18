#pragma once
#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, MWSetting) {
    MWLaunch = 1, MWDesktopOnConnect, MWDesktopFull, MWInputSource, MWCommandKeys, MWScroll,
    MWResolution, MWRate, MWQuality, MWResetVideo, MWClipboard, MWFile, MWLockOnExit
};

@interface MWSettingsWindow : NSWindow <NSToolbarDelegate>
- (instancetype)initWithTarget:(id)target;
- (void)refresh:(NSDictionary *)model;
@end
