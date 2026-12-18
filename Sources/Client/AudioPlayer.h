#pragma once
#import <Foundation/Foundation.h>

@interface MWAudioPlayer : NSObject
- (BOOL)start;
- (void)play:(NSString *)pcm;
- (void)stop;
@end
