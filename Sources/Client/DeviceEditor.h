#pragma once
#import <AppKit/AppKit.h>
#import "Endpoint.h"

// Returns { name, endpoint } for the caller to save, or nil if cancelled.
NSDictionary *MWEditDevice(NSWindow *parent, NSString *currentName, MWEndpoint *current);
