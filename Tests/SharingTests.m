#import "SharingPolicy.h"
#import "AppAudio.h"
#import "PreviewPolicy.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        NSArray *keys = MWParseExclusions(@"com.apple.Mail, com.apple.mail，org.example.Chat\n");
        assert(keys.count == 2 && MWExcludes([NSSet setWithArray:keys], @"com.apple.MAIL"));
        assert(MWExcludes([NSSet setWithArray:keys], nil));
        assert(!MWExcludes([NSSet setWithArray:keys], @"com.apple.mail.other"));
        assert(!MWParseExclusions(@"com..example") && !MWParseExclusions(@"invalid*"));
        assert(MWExcludes(nil, @"org.example") && !MWExcludes([NSSet set], nil));
        assert(MWParseExclusions(@"  ").count == 0);

        CGSize points = CGSizeMake(2560, 1440);
        assert(CGSizeEqualToSize(MWPreviewSize(points, true), CGSizeMake(5120, 2880)));
        assert(CGSizeEqualToSize(MWPreviewSize(points, false), points));
        assert(MWPreviewPeriod(false, false, true, 4) < MWPreviewPeriod(false, false, false, 4));
        assert(MWPreviewPeriod(true, false, true, 4) > MWPreviewPeriod(false, false, false, 4));
        assert(MWPreviewPeriod(false, true, true, 4) > MWPreviewPeriod(false, false, true, 4));
        for (NSNumber *interleaved in @[ @NO, @YES ]) {
            AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                     sampleRate:MWAudioRate
                                                                       channels:2
                                                                    interleaved:interleaved.boolValue];
            AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:480];
            b.frameLength = 480;
            for (unsigned i = 0; i < b.frameLength; i++) {
                b.floatChannelData[0][i * b.stride] = i ? .25 : NAN;
                b.floatChannelData[1][i * b.stride] = -2.;
            }
            NSData *d = MWPCM16(b);
            AVAudioPCMBuffer *result = MWDecodeAudio([d base64EncodedStringWithOptions:0]);
            assert(d.length == 1920 && result.frameLength == 480 && result.floatChannelData[0][0] == 0);
            assert(fabs(result.floatChannelData[0][22] - .25) < .0001 && result.floatChannelData[1][22] < -.99);
        }
        assert(!MWDecodeAudio(@"bad") && !MWDecodeAudio(@"YQ==") && !MWDecodeAudio(nil));
        puts("OK: privacy exclusions, adaptive previews and synthetic stereo PCM without recording or playback.");
    }
}
