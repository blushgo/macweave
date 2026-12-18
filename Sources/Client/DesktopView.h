#pragma once
#import "Windows.h"
#import "Desktop.h"

@interface MWDesktopView : NSObject
@property(nonatomic, weak) id<MWWindowSession> owner;
- (Twin *)desktopWindow;
- (NSString *)desktopTitle;
- (BOOL)desktopLive;
- (BOOL)desktopSpaceActive;
- (BOOL)desktopPending;
- (BOOL)stageBackgroundDesktop;
- (BOOL)desktopNeedsForeground;
- (void)beginDesktopRestore:(Twin *)target;
- (void)finishDesktopRestore:(Twin *)front;
- (void)updateDesktopMode;
- (void)desktopClosed:(Twin *)w;
- (void)resetDesktop;
- (void)desktopList:(NSDictionary *)info session:(Link *)session user:(NSString *)user;
- (void)showDesktop;
- (BOOL)desktopReadyForInput:(NSDictionary *)video;
- (void)desktopEvent:(NSString *)op data:(NSDictionary *)data focused:(NSDictionary *)focused;
- (void)desktopPreview:(NSData *)data token:(uint32_t)token;
@end
