#pragma once
#import "Desktop.h"
#import "Capture.h"

@interface MWDesktopSource : NSObject
@property(nonatomic, readonly) MWViewMode mode;
- (void)demote;
@property(nonatomic, readonly) NSDictionary *info;
- (void)update:(SCShareableContent *)content lane:(VideoLane *)lane;
- (void)select:(NSDictionary *)command lane:(VideoLane *)lane;
- (void)input:(NSDictionary *)command focused:(NSNumber *)focus row:(NSDictionary *)row window:(id)window;
@end
