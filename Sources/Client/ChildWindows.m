#import "Windows.h"
#import "DesktopView.h"

// Reconcile after an entire catalog, so ordering of SCWindow entries does
// not decide which window owns a sheet. The parent can become ready later.
void syncChildWindows(NSDictionary<NSNumber *, Twin *> *twins) {
    for (Twin *child in twins.allValues) {
        NSNumber *key = child.row[@"parent"];
        if (!key.unsignedIntValue && !child.parentWindow)
            continue;
        Twin *parent = key.unsignedIntValue ? twins[key] : nil;
        CGRect frame = parent ? MWChildFrame(parent.frame, parent.row, child.row) : CGRectZero;
        for (NSWindow *ancestor = parent; ancestor; ancestor = ancestor.parentWindow)
            if (ancestor == child) {
                frame = CGRectZero;
                break;
            }
        BOOL available = !CGRectIsEmpty(frame) && child.ready && parent.ready && parent.visible &&
                         !parent.miniaturized && ![parent.row[@"hidden"] boolValue] &&
                         ![child.row[@"hidden"] boolValue] && ![child.row[@"mini"] boolValue];
        if (!available || child.parentWindow != parent) {
            [child.parentWindow removeChildWindow:child];
            if (child.visible)
                [child orderOut:nil];
        }
        if (!available || parent.changing || !parent.session.isSelected || parent.session.desktopView.desktopSpaceActive)
            continue;
        if (!CGRectEqualToRect(frame, child.frame))
            [child setFrame:frame display:YES];
        if (!child.parentWindow)
            [parent addChildWindow:child ordered:NSWindowAbove];
        if (!child.visible && parent.onActiveSpace)
            [child orderWindow:NSWindowAbove relativeTo:parent.windowNumber];
    }
}
