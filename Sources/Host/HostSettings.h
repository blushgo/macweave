#pragma once
#import <AppKit/AppKit.h>

void MWShowHostSettings(void);
void MWShowHostStatus(BOOL waiting, BOOL windows, BOOL desktop, void (^stop)(void));

extern NSString *MWViewerLabel;
