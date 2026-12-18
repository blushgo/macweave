#pragma once
#import <Foundation/Foundation.h>

// Keep this an allowlist. New commands must never inherit pointer privileges.
static inline BOOL MWPointerOperation(NSString *op) {
    return [op isEqual:@"move"] || [op isEqual:@"down"] || [op isEqual:@"up"] ||
           [op isEqual:@"drag"] || [op isEqual:@"scroll"];
}
