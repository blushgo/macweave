#pragma once
#import "Wire.h"
#include <stdio.h>

// One transfer at a time over the existing control channel. A base64 upload
// part fits even when every slash is escaped by NSJSONSerialization.
enum {
    MWTransferText = 1,
    MWTransferFiles = 2,
    MWTextLimit = 16 * 1024,
    MWFileLimit = 1024 * 1024,
    MWPartSize = 16 * 1024,
    MWTransferLifetime = 60
};

static inline BOOL MWUnsigned(id value, NSUInteger limit) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() &&
           [value unsignedLongLongValue] <= limit && [value isEqual:@([value unsignedLongLongValue])];
}
static inline BOOL MWTransferName(id name) {
    if (![name isKindOfClass:NSString.class] || ![name length] || [name length] > 180 ||
        [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 180 || [name hasPrefix:@"."])
        return NO;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
    return [name isEqual:[name stringByTrimmingCharactersInSet:spaces]] &&
           [name rangeOfCharacterFromSet:separators].location == NSNotFound &&
           [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
           [name rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound;
}
static inline NSData *MWDecode(id raw, NSUInteger limit) {
    if (![raw isKindOfClass:NSString.class] || ![raw length] || [raw length] > 4 * ((limit + 2) / 3))
        return nil;
    NSData *data = [[NSData alloc] initWithBase64EncodedString:raw options:0];
    return data.length && data.length <= limit && [raw isEqual:[data base64EncodedStringWithOptions:0]] ? data : nil;
}
static inline NSData *MWTextBytes(NSString *text) {
    if (!text.length || text.length > MWTextLimit || [text rangeOfString:@"\0"].location != NSNotFound)
        return nil;
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    return bytes.length <= MWTextLimit ? bytes : nil;
}
static inline NSString *MWDecodeText(id raw) {
    NSData *bytes = MWDecode(raw, MWTextLimit);
    NSString *text = bytes ? [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] : nil;
    return MWTextBytes(text) ? text : nil;
}
static inline BOOL MWLocalURL(NSURL *url) {
    return url.isFileURL && (!url.host.length || [url.host isEqual:@"localhost"]) && [url.path hasPrefix:@"/"];
}
static inline int MWOpenDirectory(NSURL *url) {
    if (!MWLocalURL(url))
        return -1;
    return open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY);
}
static inline BOOL MWFileInfo(int directory, NSString *name, struct stat *info) {
    return directory >= 0 && MWTransferName(name) &&
           fstatat(directory, name.fileSystemRepresentation, info, AT_SYMLINK_NOFOLLOW) == 0 &&
           S_ISREG(info->st_mode) && info->st_nlink == 1 && info->st_size > 0 && info->st_size <= MWFileLimit;
}
static inline BOOL MWUnchanged(int fd, struct stat expected) {
    struct stat s;
    return !fstat(fd, &s) && S_ISREG(s.st_mode) && s.st_nlink == 1 && s.st_dev == expected.st_dev &&
           s.st_ino == expected.st_ino && s.st_size == expected.st_size &&
           s.st_mtime == expected.st_mtime && s.st_mtimespec.tv_nsec == expected.st_mtimespec.tv_nsec &&
           s.st_ctime == expected.st_ctime && s.st_ctimespec.tv_nsec == expected.st_ctimespec.tv_nsec;
}
static inline NSData *MWReadFile(int directory, NSString *name, struct stat expected) {
    if (!MWTransferName(name) || expected.st_size <= 0 || expected.st_size > MWFileLimit)
        return nil;
    int fd = openat(directory, name.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK);
    if (fd < 0)
        return nil;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)expected.st_size];
    BOOL ok = MWUnchanged(fd, expected) && ioRead(fd, data.mutableBytes, data.length) && MWUnchanged(fd, expected);
    close(fd);
    return ok ? data : nil;
}
// Publish only a complete file. RENAME_EXCL excludes existing files and
// symlinks, even if another process creates one during the transfer.
static inline BOOL MWCreateFile(int directory, NSString *name, NSData *data) {
    if (directory < 0 || !MWTransferName(name) || !data.length || data.length > MWFileLimit)
        return NO;
    NSString *temporary = [@".macweave-" stringByAppendingString:NSUUID.UUID.UUIDString];
    const char *path = temporary.fileSystemRepresentation;
    int fd = openat(directory, path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_CREAT | O_EXCL, 0600);
    if (fd < 0)
        return NO;
    BOOL ok = ioWrite(fd, data.bytes, data.length);
    if (close(fd) || !ok || renameatx_np(directory, path, directory, name.fileSystemRepresentation, RENAME_EXCL)) {
        unlinkat(directory, path, 0);
        return NO;
    }
    return YES;
}
