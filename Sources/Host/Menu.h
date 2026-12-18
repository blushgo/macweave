#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

// Implemented in Menu.m: application menus and window controls through Accessibility.
NSArray *menuTreeFor(pid_t pid);
NSString *performMenu(NSDictionary *d, pid_t pid, CGWindowID wid);
NSDictionary *lights(id w);
