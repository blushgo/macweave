#import "DesktopSource.h"
#import "Access.h"
#import "VideoSize.h"
#import <Carbon/Carbon.h>

static BOOL protectedApp(NSString *identifier) {
    return [identifier hasPrefix:@"io.github.blushgo.macweave."] ||
           [identifier hasPrefix:@"com.apple.LocalAuthentication"] ||
           [@[ @"com.apple.loginwindow", @"com.apple.SecurityAgent", @"com.apple.authorizationhost",
               @"com.apple.UserNotificationCenter" ] containsObject:identifier];
}

@implementation MWDesktopSource {
    SCContentFilter *_filter;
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
    if ([NSUserDefaults.standardUserDefaults boolForKey:MWShareDesktop]) {
        for (SCDisplay *display in content.displays)
            if (display.displayID == CGMainDisplayID() && CGDisplayIsActive(display.displayID)) {
                main = display;
                break;
            }
    }
    if (!main || !_filter || main.displayID != _display || !CGRectEqualToRect(_bounds, main.frame)) {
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
        NSMutableArray *excluded = [NSMutableArray array];
        for (SCRunningApplication *app in content.applications)
            if (protectedApp(app.bundleIdentifier))
                [excluded addObject:app];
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
    if (!_filter || !MWDesktopRoute(_mode, _token, _display, command) || _display != CGMainDisplayID() ||
        !CGRectEqualToRect(_bounds, CGDisplayBounds(_display)) || !CGDisplayIsActive(_display) || isLocked() ||
        !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() || IsSecureEventInputEnabled() ||
        protectedApp([NSRunningApplication runningApplicationWithProcessIdentifier:active()].bundleIdentifier))
        return;
    NSDictionary *event = command[@"event"];
    if (![event isKindOfClass:NSDictionary.class])
        return;
    NSString *op = event[@"op"];
    if ([op isEqual:@"key"] || [op isEqual:@"lang"]) {
        // A display does not identify a keyboard target. Require the exact
        // current catalog window on this display and let operate recheck AX.
        if (!window || ![event[@"id"] isEqual:focus] || ![event[@"pid"] isEqual:row[@"pid"]] ||
            ![row[@"display"] isEqual:@(_display)] || ![row[@"ax"] boolValue])
            return;
        operate(event, window);
    } else {
        desktopPointer(event, _bounds);
    }
}
@end
