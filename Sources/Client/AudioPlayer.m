#import "AudioPlayer.h"
#import "AppAudio.h"

@implementation MWAudioPlayer {
    AVAudioEngine *engine;
    AVAudioPlayerNode *player;
    NSUInteger pending;
}
- (BOOL)start {
    engine = [AVAudioEngine new];
    player = [AVAudioPlayerNode new];
    [engine attachNode:player];
    if (![engine.outputNode outputFormatForBus:0].channelCount)
        return NO;
    [engine connect:player to:engine.mainMixerNode format:MWAudioFormat()];
    if (![engine startAndReturnError:nil])
        return NO;
    [player play];
    return YES;
}
- (void)play:(NSString *)pcm {
    if (!engine.running || pending >= 5)
        return;
    AVAudioPCMBuffer *buffer = MWDecodeAudio(pcm);
    if (!buffer)
        return;
    pending++;
    [player scheduleBuffer:buffer completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->pending)
                self->pending--;
        });
    }];
}
- (void)stop {
    [player stop];
    [engine stop];
}
@end
