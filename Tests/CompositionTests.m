#import "Composition.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        CGRect window = CGRectMake(162, 135, 856, 554);
        for (int i = 0; i < 5; ++i)
            assert(MWPanelSample(window, YES) == MWRetryPanel);
        assert(MWPanelSample(window, NO) == MWReadPanel);
        assert(MWPanelSample(CGRectZero, YES) == MWNoPanel);
        CGRect panel = CGRectMake(367, 501, 397, 28);
        assert(MWMatchesPanel(44, 44, 20, window, panel));
        assert(!MWMatchesPanel(0, 0, 20, window, panel));
        assert(!MWMatchesPanel(44, 45, 20, window, panel));
        assert(!MWMatchesPanel(44, 44, 0, window, panel));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectMake(200, 170, 35, 28)));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectMake(200, 170, 1800, 28)));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectMake(200, 170, 360, 10)));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectMake(200, 170, 600, 370)));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectOffset(panel, 2560, 0)));
        assert(!MWMatchesPanel(44, 44, 20, window, CGRectMake(NAN, 100, 380, 30)));
        // A candidate may cross the lower edge of its parent.
        assert(MWMatchesPanel(44, 44, 20, window, CGRectMake(360, 691, 290, 28)));
        CGRect relative = CGRectOffset(panel, -window.origin.x, -window.origin.y);
        CGRect local = CGRectMake(162, 751, 856, 554);
        assert(CGRectEqualToRect(MWPanelFrame(local, relative, window.size), CGRectMake(367, 911, 397, 28)));
        assert(CGRectEqualToRect(MWPanelFrame(CGRectOffset(local, -1900, 40), relative, window.size),
                                 CGRectMake(-1533, 951, 397, 28)));
        assert(CGRectIsEmpty(MWPanelFrame(local, CGRectOffset(relative, 2400, 0), window.size)));
        assert(CGRectIsEmpty(MWPanelFrame(local, unpack(@[ @1, @2, @"397", @28 ]), window.size)));
        assert(CGRectIsEmpty(MWPanelFrame(CGRectZero, relative, window.size)));
        CGRect virtualScreen = CGRectMake(2560, 0, 2560, 1440);
        assert(MWMatchesPanel(44, 44, 20, virtualScreen, CGRectOffset(panel, 2560, 0)));
        assert(CGRectEqualToRect(MWPanelFrame(CGRectMake(0, 0, 1280, 720), panel, virtualScreen.size),
                                 CGRectMake(183.5, 455.5, 198.5, 14)));
        assert(CGRectIsEmpty(MWPanelFrame(local, relative, CGSizeZero)));
        puts("OK: composition ownership, popup geometry and scaled display coordinates.");
        return 0;
    }
}
