#import "Desktop.h"
#import "VideoProfile.h"
#import "Wire.h"
#include <assert.h>

static void testRouting(void) {
    NSArray *rect = @[ @0, @0, @2560, @1440 ];
    NSDictionary *request = @{@"mode" : @2, @"display" : @9, @"rect" : rect, @"token" : @5};
    assert(MWDesktopSelection(request, 4, 9, rect));
    assert(!MWDesktopSelection(request, 5, 9, rect));
    assert(!MWDesktopSelection(request, 8, 9, rect));
    assert(!MWDesktopSelection(request, 0, 10, rect));
    assert(!MWDesktopSelection(request, 0, 9, @[]));
    for (id token in @[ @0, @(-1), @1.5, @4294967297, @"1", NSNull.null ]) {
        NSMutableDictionary *bad = request.mutableCopy;
        bad[@"token"] = token;
        assert(!MWDesktopSelection(bad, 0, 9, rect));
    }
    assert(!MWDesktopRoute(MWViewOff, 5, 9, request));
    assert(!MWDesktopRoute(MWViewPreview, 5, 9, request));
    assert(!MWDesktopRoute(MWViewLive, 5, 8, request));
    assert(!MWDesktopRoute(MWViewLive, 6, 9, request));
    assert(MWDesktopRoute(MWViewLive, 5, 9, request));
    NSDictionary *rebuilt = @{@"mode" : @(MWViewOff), @"token" : @5};
    assert(MWDesktopNeedsRefresh(rebuilt, MWViewLive, 5));
    assert(MWDesktopNeedsRefresh(rebuilt, MWViewPreview, 5));
    assert(!MWDesktopNeedsRefresh(rebuilt, MWViewOff, 5));
    assert(!MWDesktopNeedsRefresh(rebuilt, MWViewLive, 6));
    assert(!MWDesktopNeedsRefresh(request, MWViewLive, 5));
    MWHeader h = {.magic = MWMagic, .kind = MWPreview, .count = 4, .wid = MWDesktopID, .epoch = 1};
    assert(validHeader(h));
}
static void testDesktopPoints(void) {
    CGSize remote = CGSizeMake(2560, 1440);
    CGRect bounds = CGRectMake(0, 0, remote.width, remote.height);
    assert(CGSizeEqualToSize(MWCaptureSize(remote, 2), CGSizeMake(5120, 2880)));
    CGPoint p, q;
    assert(MWDesktopPoint(CGPointMake(0, 1440), remote, remote, &p));
    assert(CGPointEqualToPoint(p, CGPointZero));
    assert(MWDesktopPoint(CGPointMake(2560, 0), remote, remote, &p));
    assert(MWScreenPoint((@{@"x" : @(p.x), @"y" : @(p.y)}), bounds, &q));
    assert(CGPointEqualToPoint(q, CGPointMake(2559, 1439)));
    CGSize view = CGSizeMake(1280, 800);
    assert(!MWDesktopPoint(CGPointMake(400, 39), view, remote, &p));
    assert(!MWDesktopPoint(CGPointMake(400, 761), view, remote, &p));
    assert(!MWDesktopPoint(CGPointMake(1, 200), CGSizeMake(1600, 720), remote, &p));
    assert(!MWDesktopPoint(CGPointMake(NAN, 255), view, remote, &p));
    assert(MWDesktopPoint(CGPointMake(640, 400), view, remote, &p));
    assert(CGPointEqualToPoint(p, CGPointMake(.5, .5)));
    assert(MWScreenPoint((@{@"x" : @(p.x), @"y" : @(p.y)}), CGRectOffset(bounds, -2560, 20), &q));
    assert(CGPointEqualToPoint(q, CGPointMake(-1280, 740)));
    for (NSDictionary *bad in @[ @{}, @{@"x" : @1, @"y" : @0}, @{@"x" : @"0", @"y" : @0},
                                 @{@"x" : @0, @"y" : @(-1)}, @{@"x" : @0, @"y" : @(NAN)} ])
        assert(!MWScreenPoint(bad, bounds, &q));
}
static void testVideoProfile(void) {
    NSDictionary *defaults = MWDefaultVideoProfile();
    assert(MWValidVideoProfile(defaults) && [defaults[@"fps"] isEqual:@60]);
    CGSize original = CGSizeMake(5120, 2880);
    assert(CGSizeEqualToSize(MWLimitedSize(original, defaults), original));
    for (NSNumber *cap in @[@3840, @2560, @1920]) {
        NSDictionary *profile = @{@"edge":cap, @"fps":@30, @"quality":@"detail"};
        assert(MWValidVideoProfile(profile));
        int edge = cap.intValue;
        assert(CGSizeEqualToSize(MWLimitedSize(original, profile), CGSizeMake(edge, edge * 9 / 16)));
        assert(CGSizeEqualToSize(MWLimitedSize(CGSizeMake(2880, 5120), profile), CGSizeMake(edge * 9 / 16, edge)));
        assert(CGSizeEqualToSize(MWLimitedSize(CGSizeMake(800, 600), profile), CGSizeMake(800, 600)));
    }
    for (id bad in @[NSNull.null, @"invalid", @{}, @[], @{@"edge":@0, @"fps":@60}])
        assert(!MWValidVideoProfile(bad));
    for (NSString *key in @[@"edge", @"fps", @"quality", @"extra"]) {
        for (id value in @[@NO, @(-1), @59.9, @"unknown", NSNull.null]) {
            NSMutableDictionary *profile = defaults.mutableCopy;
            profile[key] = value;
            assert(!MWValidVideoProfile(profile));
        }
    }
    assert(MWVideoBitrate(5120, 2880, @"balanced") == 44236800);
    assert(MWVideoBitrate(5120, 2880, @"detail") == 66355200);
    assert(MWVideoBitrate(5120, 2880, @"economy") == 22118400);
    assert(MWLoginWidth == 2560 && MWLoginHeight == 1440 && MWLoginFPS == 30);
}
int main(void) {
    @autoreleasepool {
        testVideoProfile();
        testRouting();
        testDesktopPoints();
        puts("OK: desktop mode transitions, stale input, 5K scale, Dock edges and letterboxing.");
    }
}
