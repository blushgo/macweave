#import "DesktopSource.h"
#import "Access.h"
#import "Input.h"
#import "VideoSize.h"
#import <Carbon/Carbon.h>

@implementation MWDesktopSource {
    SCContentFilter *_filter;
    NSSet *_protectedPIDs;
    CGDirectDisplayID _display;
    CGRect _bounds;
    CGSize _size;
    uint32_t _token;
    double _lastPreview;
}
- (NSDictionary *)info {
    if (!_filter)
        return @{};
    return @{@"display" : @(_display), @"rect" : shape(_bounds), @"mode" : @(_mode), @"token" : @(_token)};
}
- (void)update:(SCShareableContent *)content lane:(VideoLane *)lane {
    SCDisplay *main = nil;
    if (MWDesktopAllowed) {
        for (SCDisplay *display in content.displays)
            if (display.displayID == CGMainDisplayID() && CGDisplayIsActive(display.displayID)) {
                main = display;
                break;
            }
    }
    NSMutableArray *excluded = [NSMutableArray array];
    NSMutableSet *pids = [NSMutableSet set];
    for (SCRunningApplication *app in content.applications)
        if (MWProtectedApplication(app.bundleIdentifier)) {
            [excluded addObject:app];
            [pids addObject:@(app.processID)];
        }
    if (!main || !_filter || main.displayID != _display || !CGRectEqualToRect(_bounds, main.frame) ||
        ![_protectedPIDs isEqual:pids]) {
        if (_filter) {
            if (_mode == MWViewLive) {
                releaseInput();
                [lane stop];
            }
            _filter = nil;
            _mode = MWViewOff;
        }
        if (!main || !goodRect(main.frame))
            return;
        _protectedPIDs = pids;
        _filter = [[SCContentFilter alloc] initWithDisplay:main excludingApplications:excluded exceptingWindows:@[]];
        _filter.includeMenuBar = YES;
        _display = main.displayID;
        _bounds = main.frame;
        _size = MWCaptureSize(_bounds.size, _filter.pointPixelScale);
    }
    if (_mode == MWViewLive)
        [lane followDesktop:_filter size:_size];
    // The high-resolution still stays in memory while a different window owns HEVC.
    BOOL fallback = _mode == MWViewLive && !lane.stats[@"id"];
    if ((_mode == MWViewPreview || fallback) && now() - _lastPreview >= (fallback ? .5 : 2.0)) {
        _lastPreview = now();
        sendDesktopPreview(_filter, _size, _token);
    }
}
- (void)demote {
    if (_mode == MWViewLive) {
        _mode = MWViewPreview;
        _lastPreview = 0;
    }
}
- (void)select:(NSDictionary *)d lane:(VideoLane *)lane {
    NSNumber *token = d[@"token"], *mode = d[@"mode"];
    if (!_filter || !MWDesktopSelection(d, _token, _display, shape(_bounds)))
        return;
    if (_mode == MWViewLive || mode.intValue == MWViewLive) {
        releaseInput();
        [lane stop];
    }
    _token = token.unsignedIntValue;
    _mode = mode.intValue;
    _lastPreview = 0;
    if (_mode == MWViewLive)
        [lane followDesktop:_filter size:_size];
}
- (void)input:(NSDictionary *)command focused:(NSNumber *)focus row:(NSDictionary *)row window:(id)window {
    if (!_filter || !MWDesktopRoute(_mode, _token, _display, command))
        return;
    if (_display != CGMainDisplayID() ||
        !CGRectEqualToRect(_bounds, CGDisplayBounds(_display)) || !CGDisplayIsActive(_display) || isLocked() ||
        !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() ||
        MWProtectedApplication([NSRunningApplication runningApplicationWithProcessIdentifier:active()].bundleIdentifier)) {
        cancelPointer();
        return;
    }
    NSDictionary *event = command[@"event"];
    if (![event isKindOfClass:NSDictionary.class])
        return;
    NSString *op = event[@"op"];
    if ([op isEqual:@"key"] || [op isEqual:@"lang"]) {
        // A display does not identify a keyboard target. Require the exact
        // current catalog window on this display and let operate recheck AX.
        if (IsSecureEventInputEnabled() || !window || ![event[@"id"] isEqual:focus] || ![event[@"pid"] isEqual:row[@"pid"]] ||
            ![row[@"display"] isEqual:@(_display)] || ![row[@"ax"] boolValue])
            return;
        operate(event, window);
    } else {
        desktopPointer(event, _bounds);
    }
}
@end
