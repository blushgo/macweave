#pragma once
#import <Foundation/Foundation.h>

static NSString *const MWExcludedBundleIDs = @"ExcludedBundleIDs";
static NSString *const MWAllowAudio = @"AllowApplicationAudio";
static NSString *const MWAllowText = @"AllowTextTransfer";
static NSString *const MWAllowFiles = @"AllowFileTransfer";

// Empty means no custom exclusions. Invalid input must never silently clear a list.
static inline NSArray<NSString *> *MWParseExclusions(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length > 16384)
        return nil;
    NSMutableOrderedSet *items = [NSMutableOrderedSet orderedSet];
    NSCharacterSet *separator = [NSCharacterSet characterSetWithCharactersInString:@" ,，\t\r\n"];
    for (NSString *key in [text.lowercaseString componentsSeparatedByCharactersInSet:separator]) {
        if (!key.length)
            continue;
        if (key.length > 255 || [key rangeOfString:@"^[a-z0-9-]+(\\.[a-z0-9-]+)+$"
                                           options:NSRegularExpressionSearch].location == NSNotFound)
            return nil;
        [items addObject:key];
    }
    return items.array;
}
static inline BOOL MWExcludes(NSSet *keys, NSString *identifier) {
    // Unknown owners are ambiguous when the user has set any exclusion.
    return !keys || (keys.count && (!identifier.length || [keys containsObject:identifier.lowercaseString]));
}

// A session is a new process. Snapshot once before enumerating any windows.
extern NSSet<NSString *> *MWExclusions;
extern BOOL MWDesktopAllowed;
extern BOOL MWAudioAllowed;
