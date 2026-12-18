#pragma once
#import <Foundation/Foundation.h>
#include <unistd.h>

// The only metadata sent to a slot is the application name and its bundle ID.
// No file names, document titles, image data, command line arguments or sockets.
#define MW_DOCK_SLOTS 24

static inline NSDictionary *MWReadDockIdentity(int fd) {
    uint8_t bytes[2048];
    size_t used = 0;
    while (used < sizeof(bytes)) {
        ssize_t n = read(fd, bytes + used, sizeof(bytes) - used);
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
