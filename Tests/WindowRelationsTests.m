#import "WindowRelations.h"
#include <assert.h>

static void popupRoles(void) {
    assert([MWTransientKind(@"AXSheet", nil) isEqual:@"sheet"]);
    assert([MWTransientKind(@"AXPopover", nil) isEqual:@"popover"]);
    assert([MWTransientKind(@"AXWindow", @"AXPopover") isEqual:@"popover"]);
    assert([MWTransientKind(@"AXWindow", @"AXSystemDialog") isEqual:@"dialog"]);
    assert([MWTransientKind(@"AXWindow", @"AXDialog") isEqual:@"dialog"]);
    assert(!MWTransientKind(@"AXWindow", @"AXStandardWindow"));
    assert(!MWTransientKind(@"AXWindow", @"AXFloatingWindow"));
    assert(!MWTransientKind(@"AXButton", @"AXDialog"));
    assert(!MWTransient(@{@"id" : @49}));
    assert(MWTransient(@{@"parent" : @49}));
    assert(MWTransient(@{@"kind" : @"dialog"}));
    assert(MWCanControlTransient(@"sheet", 77, 12, 77, 12));
    assert(!MWCanControlTransient(@"sheet", 77, 12, 77, 11));
    assert(!MWCanControlTransient(@"popover", 77, 12, 88, 12));
    assert(!MWCanControlTransient(@"dialog", 77, 12, 77, 0));
    assert(!MWCanControlTransient(@"dialog", 1, 12, 1, 12));
    assert(!MWCanControlTransient(@"sheet", 77, 0, 77, 0));
    assert(MWProtectedApplication(@"com.apple.SecurityAgent"));
    assert(MWProtectedApplication(@"com.apple.authorizationhost"));
    assert(MWProtectedApplication(@"com.apple.LocalAuthentication.UI"));
    assert(MWProtectedApplication(@"com.apple.CoreAuthUI"));
    assert(MWProtectedApplication(@"com.apple.loginwindow"));
    assert(MWProtectedApplication(@"com.apple.UserNotificationCenter"));
    assert(MWProtectedApplication(@"io.github.blushgo.macweave.host"));
    assert(!MWProtectedApplication(@"com.apple.TextEdit"));
}
static void focusTransitions(void) {
    NSNumber *owner = MWKeyOwner(123, 456);
    assert(!MWKeyOwner(0, 456));
    assert(!MWKeyOwner(123, 0));
    assert(MWKeyTransition(nil, owner, YES, NO));
    assert(!MWKeyTransition(owner, owner, YES, NO));
    assert(MWKeyTransition(owner, owner, YES, YES));
    assert(MWKeyTransition(owner, owner, NO, NO));
    assert(!MWKeyTransition(nil, owner, YES, YES));
    assert(!MWKeyTransition(nil, owner, NO, NO));
    assert(!MWKeyTransition(owner, owner, NO, YES));
    // A key held over a modal transition never repeats into a sibling, even
    // when both documents are owned by the same app.
    assert(!MWKeyTransition(owner, MWKeyOwner(123, 457), YES, YES));
    assert(!MWKeyTransition(owner, MWKeyOwner(123, 457), NO, NO));
    assert(!MWKeyTransition(owner, MWKeyOwner(124, 456), NO, NO));
}
static void attachments(void) {
    NSDictionary *parent = @{@"pid" : @201, @"id" : @3, @"display" : @10, @"rect" : @[ @200, @80, @900, @640 ]};
    NSMutableDictionary *child = [@{@"pid" : @201, @"id" : @4, @"parent" : @3, @"display" : @10,
                                    @"rect" : @[ @420, @120, @280, @110 ]} mutableCopy];
    CGRect local = CGRectMake(-1000, 120, 900, 640);
    assert(CGRectEqualToRect(MWChildFrame(local, parent, child), CGRectMake(-780, 610, 280, 110)));
    CGRect scaled = CGRectMake(40, 60, 450, 320);
    assert(CGRectEqualToRect(MWChildFrame(scaled, parent, child), CGRectMake(150, 305, 140, 55)));
    assert(CGRectIsEmpty(MWChildFrame(local, nil, child)));
    child[@"pid"] = @202;
    assert(CGRectIsEmpty(MWChildFrame(local, parent, child)));
    child[@"pid"] = @201;
    child[@"parent"] = @4;
    assert(CGRectIsEmpty(MWChildFrame(local, parent, child)));
    child[@"parent"] = @3;
    child[@"id"] = @3;
    assert(CGRectIsEmpty(MWChildFrame(local, parent, child)));
    child[@"id"] = @4;
    child[@"display"] = @99;
    assert(CGRectIsEmpty(MWChildFrame(local, parent, child)));
    child[@"display"] = @10;
    child[@"rect"] = @[ @0, @(NAN), @280, @10 ];
    assert(CGRectIsEmpty(MWChildFrame(local, parent, child)));
}

int main(void) {
    @autoreleasepool {
        popupRoles();
        focusTransitions();
        attachments();
        puts("OK: modal ownership, protected bundles, key lifetimes and scaled child window positions.");
    }
    return 0;
}
