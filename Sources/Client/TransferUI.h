#pragma once
#import "Link.h"

void MWTransferStart(Link *link, id capabilities);
void MWTransferStop(void);
void MWTransferMenu(NSMenu *menu);
void MWTransferReceive(NSDictionary *event);
BOOL MWTransferAcceptsDrop(void);
BOOL MWTransferDrop(NSWindow *window, NSURL *url);
