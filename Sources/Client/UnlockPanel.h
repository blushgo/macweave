#pragma once
#import <Foundation/Foundation.h>
@class MWAutoUnlock, MWEndpoint;

// The sole enrollment surface is a local menu action, never a remote request.
void MWEditAutoUnlock(MWAutoUnlock *option, MWEndpoint *endpoint, NSString *(^verifiedBinding)(void));
