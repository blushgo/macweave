#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

// Implemented in Displays.m: temporary extended displays for local full screen.
void shutdownDisplays(void);
int extraDisplays(void);
NSString *toggleRemote(pid_t pid, CGWindowID num, id window, BOOL full);
void displayMaintenance(void);
