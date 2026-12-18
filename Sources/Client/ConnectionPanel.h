#pragma once
#import <AppKit/AppKit.h>
#import "Endpoint.h"

@interface MWConnectionPanel : NSWindow
- (instancetype)initWithTarget:(id)target;
- (void)offerLogin;
- (void)offerDesktopOnly:(BOOL)available;
- (void)renderTitle:(NSString *)title
            summary:(NSString *)summary
             detail:(NSString *)detail
               hint:(NSString *)hint
          connected:(BOOL)connected
            waiting:(BOOL)waiting
           retrying:(BOOL)retrying
         needsSetup:(BOOL)needsSetup;
- (MWEndpoint *)editEndpoint:(MWEndpoint *)current;
@end
