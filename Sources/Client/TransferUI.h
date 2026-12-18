#pragma once
#import "Link.h"

void MWTransferStart(Link *link, id capabilities);
void MWTransferStop(void);
void MWTransferMenu(NSMenu *menu);
BOOL MWTransferBusy(void);
NSUInteger MWTransferAvailable(void);
NSUInteger MWTransferEnabled(void);
void MWToggleTransfer(NSUInteger kind);
void MWTransferReceive(NSDictionary *event);
BOOL MWTransferAcceptsDrop(void);
BOOL MWTransferDrop(NSWindow *window, NSURL *url);
