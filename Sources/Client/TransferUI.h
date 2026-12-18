#pragma once
#import "Link.h"

@interface MWTransferUI : NSObject
@property(weak) Link *link;
@property(copy) NSString *peer;
@property(nonatomic) BOOL selected;
@property(readonly) BOOL acceptsDrop;
- (void)toggleKind:(NSUInteger)kind;
@property NSUInteger available, enabled;
@property(copy) NSString *token;
- (void)menu:(NSMenu *)menu;
- (void)stop;
- (BOOL)sendFile:(NSURL *)url inWindow:(NSWindow *)window;
- (void)receive:(NSDictionary *)event;
@end
