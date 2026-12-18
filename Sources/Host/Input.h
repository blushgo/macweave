#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

// Implemented in Input.m. Every event is checked against the current focus and target.
NSString *operate(NSDictionary *d, id w);
void releaseHeldKeys(void);
void releaseInput(void);
void cancelPointer(void);
void desktopPointer(NSDictionary *event, CGRect bounds);
