#pragma once
#import "Windows.h"
#import "Desktop.h"

Twin *desktopWindow(void);
NSString *desktopTitle(void);
void desktopList(NSDictionary *info, Link *session, NSString *user);
void resetDesktop(void);
void desktopDidClose(void);
void showDesktop(void);
BOOL desktopPending(void);
BOOL stageBackgroundDesktop(void);
BOOL desktopNeedsForeground(void);
BOOL desktopReadyForInput(NSDictionary *video);
void desktopEvent(NSString *op, NSDictionary *data, NSDictionary *focused);
void desktopPreview(NSData *data, uint32_t token);
BOOL desktopLive(void);
BOOL desktopSpaceActive(void);
void beginDesktopRestore(Twin *target);
void finishDesktopRestore(Twin *front);
