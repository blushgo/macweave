#pragma once
#import <Foundation/Foundation.h>
#include <unistd.h>

// One JSON line with application metadata, followed by at most one raw sRGB
// image. No document title, path, image decoder or file supplied by the peer.
#define MW_DOCK_SLOTS 24
enum { MWDockSide = 192, MWDockBytes = MWDockSide * MWDockSide * 4 };

static inline NSString *MWDockName(id value, NSString *fallback) {
    if (![value isKindOfClass:NSString.class] || [value length] > 128)
        return fallback;
    NSString *s = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length || [s hasPrefix:@"."] || [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 160 ||
        [s rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\"]].location != NSNotFound)
        return fallback;
    return s;
}

static inline void MWRemoveDockCopy(NSURL *app) {
    NSURL *directory = app.URLByDeletingLastPathComponent;
    if (![app.pathExtension isEqual:@"app"] || ![directory.lastPathComponent hasPrefix:@"MacWeaveDock-"] ||
        ![directory.URLByDeletingLastPathComponent.path.stringByStandardizingPath
              isEqual:NSTemporaryDirectory().stringByStandardizingPath])
        return;
    [NSFileManager.defaultManager removeItemAtURL:app error:nil];
    rmdir(directory.fileSystemRepresentation);
}

static inline NSDictionary *MWReadDockIdentity(int fd) {
    uint8_t bytes[2048];
    size_t used = 0;
    while (used < sizeof(bytes)) {
        // The icon may already be buffered behind this line.
        ssize_t n = read(fd, bytes + used, 1);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            break;
        used += n;
        if (bytes[used - 1] != '\n')
            continue;
        NSData *data = [NSData dataWithBytes:bytes length:used];
        id info = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([info isKindOfClass:NSDictionary.class] && [info[@"app"] isKindOfClass:NSString.class] &&
            [info[@"bundle"] isKindOfClass:NSString.class])
            return info;
        break;
    }
    return nil;
}

static inline NSData *MWReadDockPixels(int fd) {
    NSMutableData *data = [NSMutableData dataWithLength:MWDockBytes];
    size_t used = 0;
    while (used < MWDockBytes) {
        ssize_t n = read(fd, (uint8_t *)data.mutableBytes + used, MWDockBytes - used);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return nil;
        used += n;
    }
    return data;
}
