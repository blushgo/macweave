#pragma once
#import <Foundation/Foundation.h>

BOOL syncingWindows(void);
void startCatalog(BOOL syncWindows, NSDictionary *profile);
void endCatalog(void);
void request(NSDictionary *command);
