#pragma once
#import "Platform.h"

// Backpressure says nothing about whether a previously visible strip is gone.
typedef NS_ENUM(unsigned, MWCandidateSample) { MWRetryPanel, MWNoPanel, MWReadPanel };
static inline MWCandidateSample MWPanelSample(CGRect parent, BOOL busy) {
    return !goodRect(parent) ? MWNoPanel : busy ? MWRetryPanel : MWReadPanel;
}

// The system Pinyin candidate strip is hosted by the typing app on layer 20.
// It is smaller than a document and can extend just outside the editing window.
static inline BOOL MWPanelBounds(CGRect parent, CGRect panel) {
    return goodRect(parent) && goodRect(panel) &&
           panel.size.width >= 36 && panel.size.width <= 1600 && panel.size.height >= 16 &&
           panel.size.height <= 96 && CGRectIntersectsRect(CGRectInset(parent, -24, -32), panel);
}

static inline BOOL MWMatchesPanel(pid_t owner, pid_t focused, NSInteger layer, CGRect parent, CGRect panel) {
    return focused > 1 && owner == focused && layer == 20 && MWPanelBounds(parent, panel);
}

// Input rectangles are in top-left window points, even on secondary virtual displays.
static inline CGRect MWPanelFrame(CGRect local, CGRect relative, CGSize remote) {
    if (!goodRect(local) || !MWPanelBounds((CGRect){CGPointZero, remote}, relative))
        return CGRectZero;
    CGFloat sx = local.size.width / remote.width, sy = local.size.height / remote.height;
    return CGRectMake(CGRectGetMinX(local) + relative.origin.x * sx, CGRectGetMaxY(local) - CGRectGetMaxY(relative) * sy,
                      relative.size.width * sx, relative.size.height * sy);
}
