#pragma once
#import <AVFoundation/AVFoundation.h>
#include <math.h>

enum { MWAudioRate = 48000, MWAudioMaxFrames = 2048 };
static inline AVAudioFormat *MWAudioFormat(void) {
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:MWAudioRate channels:2];
}
static inline NSData *MWPCM16(AVAudioPCMBuffer *buffer) {
    if (!buffer.frameLength || buffer.frameLength > MWAudioMaxFrames ||
        buffer.format.channelCount != 2 || buffer.format.sampleRate != MWAudioRate || !buffer.floatChannelData)
        return nil;
    NSMutableData *pcm = [NSMutableData dataWithLength:buffer.frameLength * 4];
    int16_t *samples = pcm.mutableBytes;
    for (unsigned channel = 0; channel < 2; channel++) {
        const float *input = buffer.floatChannelData[channel];
        for (unsigned i = 0; i < buffer.frameLength; ++i) {
            float v = input[i * buffer.stride];
            samples[2 * i + channel] = isfinite(v) ? (int16_t)lrintf(32767 * fminf(1, fmaxf(-1, v))) : 0;
        }
    }
    return pcm;
}
static inline AVAudioPCMBuffer *MWDecodeAudio(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length > 11000)
        return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:text options:0];
    if (!data.length || data.length > MWAudioMaxFrames * 4 || data.length % 4)
        return nil;
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:MWAudioFormat()
                                                         frameCapacity:(AVAudioFrameCount)(data.length / 4)];
    pcm.frameLength = pcm.frameCapacity;
    const int16_t *input = data.bytes;
    for (unsigned channel = 0; channel < 2; channel++)
        for (unsigned i = 0; i < pcm.frameLength; ++i)
            pcm.floatChannelData[channel][i] = input[2 * i + channel] / 32768.f;
    return pcm;
}
