#pragma once
#import <AppKit/AppKit.h>
#import "Transfer.h"

// Call only for a confirmed action on a live, opted-in session.
static inline NSString *MWReadClipboard(void) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger before = board.changeCount;
    if (board.pasteboardItems.count != 1 ||
        [board availableTypeFromArray:@[NSPasteboardTypeFileURL, @"org.nspasteboard.ConcealedType",
                                        @"org.nspasteboard.TransientType"]])
        return nil;
    NSString *text = [board stringForType:NSPasteboardTypeString];
    return board.changeCount == before && MWTextBytes(text) ? text : nil;
}
static inline BOOL MWWriteClipboard(NSString *text) {
    if (!MWTextBytes(text))
        return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board prepareForNewContentsWithOptions:NSPasteboardContentsCurrentHostOnly];
    return [board setString:text forType:NSPasteboardTypeString];
}
