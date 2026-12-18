#pragma once
#import <Foundation/Foundation.h>
#include <stdatomic.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <poll.h>
#include <signal.h>

// Both peers are little-endian Macs. Identifiers are valid only inside one SSH session.
enum {
    MWProtocolVersion = 1,
    MWControl = 1,
    MWVideo = 2,
    MWPreview = 3,
    MWLoginVideo = 4,
    MWLoginID = UINT32_MAX - 1,
    MWMaxCommandBytes = 64 * 1024,
    MWMaxMessageBytes = 4 * 1024 * 1024,
    MWMaxBytes = 32 * 1024 * 1024,
    MWMagic = 0x51465531
};
typedef struct {
    uint32_t magic, count, kind, wid, epoch, keyframe, config[3], sequence;
} MWHeader;
_Static_assert(sizeof(MWHeader) == 40, "Incompatible wire layout");

static inline BOOL validHeader(MWHeader h) {
    if (h.magic != MWMagic || !h.count || h.count > MWMaxBytes || h.kind < MWControl || h.kind > MWLoginVideo)
        return NO;
    if (h.kind == MWPreview && (!h.wid || !h.epoch))
        return NO;
    if (h.kind == MWLoginVideo && !h.sequence)
        return NO;
    if ((h.kind == MWLoginVideo) != (h.wid == MWLoginID) || h.keyframe > 1)
        return NO;
    if (h.kind == MWVideo || h.kind == MWLoginVideo) {
        uint64_t n = 0;
        for (int i = 0; i < 3; i++) {
            if (!h.config[i] || h.config[i] > 65535)
                return NO;
            n += h.config[i];
        }
        if (n >= h.count || !h.wid || !h.epoch)
            return NO;
    }
    return h.kind != MWControl || h.count <= MWMaxMessageBytes;
}
static inline BOOL ioWrite(int fd, const void *bytes, size_t n) {
    const char *p = bytes;
    while (n) {
        ssize_t w = write(fd, p, n);
        if (w > 0) {
            n -= w;
            p += w;
            continue;
        }
        if (w < 0 && errno == EINTR)
            continue;
        if (w < 0 && (errno == EWOULDBLOCK || errno == EAGAIN)) {
            struct pollfd s = {fd, POLLOUT, 0};
            if (poll(&s, 1, 2000) > 0)
                continue;
        }
        return NO;
    }
    return YES;
}
static inline BOOL ioRead(int fd, void *bytes, size_t n) {
    char *p = bytes;
    while (n) {
        ssize_t r = read(fd, p, n);
        if (r > 0) {
            p += r;
            n -= r;
            continue;
        }
        if (r < 0 && errno == EINTR)
            continue;
        return NO;
    }
    return YES;
}
static inline NSData *pack(MWHeader h, NSData *body) {
    if (!body.length || body.length > MWMaxBytes)
        return nil;
    h.magic = MWMagic;
    h.count = (uint32_t)body.length;
    if (!validHeader(h))
        return nil;
    NSMutableData *d = [NSMutableData dataWithBytes:&h length:sizeof(h)];
    [d appendData:body];
    return d;
}
static inline NSData *message(NSDictionary *d) {
    if (![NSJSONSerialization isValidJSONObject:d])
        return nil;
    return pack((MWHeader){.kind = MWControl}, [NSJSONSerialization dataWithJSONObject:d options:0 error:nil]);
}
static inline NSDictionary *decodeMessage(NSData *d) {
    id v = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [v isKindOfClass:NSDictionary.class] ? v : nil;
}
