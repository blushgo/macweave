#import "VideoSize.h"
#import "Wire.h"
#import "Platform.h"
#include <assert.h>
static void testSizes(void) {
    assert(CGSizeEqualToSize(MWCaptureSize(CGSizeMake(2560, 1440), 2), CGSizeMake(5120, 2880)));
    assert(CGSizeEqualToSize(MWCaptureSize(CGSizeMake(856, 554), 2), CGSizeMake(1712, 1108)));
    assert(CGSizeEqualToSize(MWCaptureSize(CGSizeMake(2880, 5120), 2), CGSizeMake(2880, 5120)));
    assert(CGSizeEqualToSize(MWCaptureSize(CGSizeMake(NAN, 40), 2), CGSizeZero));
    assert(!MWValidVideoSize(5120, 2882));
    assert(!MWValidVideoSize(5121, 2860));
    for (int width = 50; width <= 16384; width += 101)
        for (int height = 32; height <= 16384; height += 99) {
            CGSize encoded = MWCaptureSize(CGSizeMake(width, height), 2);
            assert(MWValidVideoSize(encoded.width, encoded.height));
        }
}

int main(void) {
    @autoreleasepool {
        testSizes();
        assert(!pack((MWHeader){.kind = MWControl}, [NSData data]));
        assert(!pack((MWHeader){.kind = MWControl}, [NSMutableData dataWithLength:MWMaxMessageBytes + 1]));
        NSDictionary *m = @{@"op" : @"hello", @"v" : @(MWProtocolVersion), @"label" : @"窗口测试 · ①"};
        NSData *b = message(m);
        int f[2];
        assert(pipe(f) == 0);
        assert(ioWrite(f[1], b.bytes, b.length));
        close(f[1]);
        MWHeader h = {0};
        assert(ioRead(f[0], &h, sizeof h));
        assert(validHeader(h) && h.kind == MWControl);
        NSMutableData *d = [NSMutableData dataWithLength:h.count];
        assert(ioRead(f[0], d.mutableBytes, d.length));
        assert([decodeMessage(d) isEqual:m]);
        assert(!ioRead(f[0], &h, sizeof h));
        close(f[0]);
        MWHeader a = {.magic = MWMagic, .kind = MWVideo, .wid = 80, .epoch = 3, .count = 20, .config = {4, 6, 8}};
        assert(validHeader(a));
        MWHeader lock = a;
        lock.kind = MWLoginVideo;
        assert(!validHeader(lock));
        lock.wid = MWLoginID;
        assert(!validHeader(lock));
        lock.sequence = 1;
        assert(validHeader(lock));
        lock.epoch = 0;
        assert(!validHeader(lock));
        lock.epoch = 1;
        lock.kind = MWVideo;
        assert(!validHeader(lock));
        lock.kind = MWPreview;
        assert(!validHeader(lock));
        a.count = 18;
        assert(!validHeader(a));
        a.count = MWMaxBytes + 1;
        assert(!validHeader(a));
        a.count = 125;
        a.config[0] = 0;
        assert(!validHeader(a));
        a.kind = MWPreview;
        a.wid = 0;
        assert(!validHeader(a));
        a.wid = 1;
        a.epoch = 0;
        assert(!validHeader(a));
        a.kind = MWControl;
        a.count = 5 * 1024 * 1024;
        assert(!validHeader(a));
        a.magic = 0;
        a.count = 1;
        assert(!validHeader(a));
        assert(!decodeMessage([@"[]" dataUsingEncoding:NSUTF8StringEncoding]));
        NSRect r = NSMakeRect(-22, 103, 2560, 1440);
        assert(goodRect(r) && NSEqualRects(unpack(shape(r)), r));
        assert(!goodRect(NSMakeRect(NAN, 0, 12, 4)));
        assert(!goodRect(unpack(@[ @1, @2, @3 ])));
        assert(!goodRect(unpack(@[ @1, @2, NSNull.null, @3 ])));
        puts("OK: session header, Unicode round-trip, length limits, video config, truncation, geometry, 5K "
             "sizing.");
        return 0;
    }
}
