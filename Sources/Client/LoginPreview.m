#import "LoginPreview.h"
#import "ConnectionPanel.h"
#import "Login.h"
#import "VideoSize.h"

@implementation MWLoginPreview {
    __weak Link *connection;
    __weak MWConnectionPanel *panel;
    NSString *view;
    uint32_t epoch, displayed;
    double started, requested, lastFrame;
    unsigned retries;
}
- (instancetype)initWithLink:(Link *)link panel:(MWConnectionPanel *)window {
    if ((self = [super init])) {
        connection = link;
        panel = window;
    }
    return self;
}
- (void)stop {
    [panel clearLoginPreview];
    if (view)
        [connection post:@{@"op":@"loginEnd", @"view":view}];
    view = nil;
    displayed = 0;
    started = requested = lastFrame = 0;
}
- (void)expire {
    [self stop];
    retries++;
}
- (void)receive:(NSDictionary *)reply {
    if ([view isEqual:reply[@"view"]] && epoch == MWLoginEpoch(reply[@"epoch"]) &&
        [reply[@"result"] isEqual:@"expired"])
        [self expire];
}
- (void)tick {
    double t = now();
    if (view && !MWLoginFresh(lastFrame ?: started, t))
        [self expire];
    if (retries > 2 || (requested && t - requested < .3))
        return;
    BOOL first = !view;
    if (first) {
        view = NSUUID.UUID.UUIDString;
        epoch = [connection nextLoginEpoch];
        started = t;
    }
    requested = t;
    [connection post:@{@"op":@"loginPreview", @"view":view, @"epoch":@(epoch),
                       @"wake":@(first && !retries)}];
}
- (void)present:(CMSampleBufferRef)sample header:(MWHeader)h {
    if (!view || h.kind != MWLoginVideo || h.wid != MWLoginID || epoch != h.epoch ||
        h.sequence <= displayed || !MWLoginFresh(lastFrame ?: started, now()))
        return;
    CVImageBufferRef image = sample ? CMSampleBufferGetImageBuffer(sample) : NULL;
    if (!image || CVPixelBufferGetWidth(image) > MWLoginPreviewWidth ||
        CVPixelBufferGetHeight(image) > MWLoginPreviewHeight || ![panel presentLoginPreview:sample]) {
        [self expire];
        return;
    }
    displayed = h.sequence;
    lastFrame = now();
}
@end
