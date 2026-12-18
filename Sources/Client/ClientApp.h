#pragma once
#import <AppKit/AppKit.h>

// The application owns navigation. Only Controller owns a peer's state and network I/O.
// Defined in Library.m.
@class Controller, MWLibrary, MWConnectionPanel, MWSettingsWindow;
extern Controller *controller;
extern MWLibrary *library;
extern MWConnectionPanel *status;
extern MWSettingsWindow *preferences;
extern BOOL dirty, shuttingDown;
extern int menuDepth;

// Rebuild the menu bar on the next tick.
void updateMenus(void);
