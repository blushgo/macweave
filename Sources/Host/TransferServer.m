#import "TransferServer.h"
#include <dirent.h>

static int openBox(NSURL *home, BOOL inbox) {
    int fd = MWOpenDirectory(home);
    for (NSString *part in @[@"MacWeave", inbox ? @"Inbox" : @"Outbox"]) {
        if (fd < 0)
            return -1;
        const char *name = part.fileSystemRepresentation;
        if (inbox && mkdirat(fd, name, 0700) && errno != EEXIST) {
            close(fd);
            return -1;
        }
        int child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY);
        close(fd);
        struct stat info;
        if (child < 0)
            return -1;
        if (fstat(child, &info) || info.st_uid != geteuid() || (info.st_mode & 0022)) {
            close(child);
            return -1;
        }
        fd = child;
    }
    return fd;
}
// The sender selects one file by placing it in Outbox. No remote path,
// directory listing or wildcard can be supplied by the requesting viewer.
static NSString *selection(int fd) {
    int duplicate = dup(fd);
    if (duplicate < 0)
        return nil;
    DIR *stream = fdopendir(duplicate);
    if (!stream) {
        close(duplicate);
        return nil;
    }
    NSString *name = nil;
    while (YES) {
        errno = 0;
        struct dirent *e = readdir(stream);
        if (!e) {
            if (errno)
                name = nil;
            break;
        }
        if (e->d_name[0] == '.')
            continue;
        NSString *file = [NSString stringWithUTF8String:e->d_name];
        if (name || !MWTransferName(file)) {
            name = nil;
            break;
        }
        name = file;
    }
    closedir(stream);
    return name;
}

@implementation MWTransferServer {
    NSURL *_home;
    NSString *(^_read)(void);
    BOOL (^_write)(NSString *);
    NSString *_token, *_name;
    struct stat _offered;
    NSMutableData *_upload;
    NSUInteger _size;
    double _expires;
}
- (instancetype)initWithHome:(NSURL *)home read:(NSString *(^)(void))read write:(BOOL (^)(NSString *))write {
    if ((self = [super init])) {
        _home = home;
        _read = [read copy];
        _write = [write copy];
    }
    return self;
}
- (void)reset {
    _token = nil;
    _upload = nil;
    _name = nil;
    _size = 0;
}
- (void)expireAt:(double)time {
    if (_token && time >= _expires)
        [self reset];
}
- (NSDictionary *)handle:(NSDictionary *)request allowed:(NSUInteger)flags time:(double)time {
    [self expireAt:time];
    NSString *token = request[@"token"], *action = request[@"action"];
    if (![request[@"op"] isEqual:@"transfer"] || ![token isKindOfClass:NSString.class] ||
        token.length != 36 || ![[NSUUID alloc] initWithUUIDString:token])
        return nil;
    NSMutableDictionary *reply = [@{@"event" : @"transfer", @"token" : token, @"action" : @"error"} mutableCopy];
    if (_token && ![token isEqual:_token])
        return reply;
    if (!_token && (flags & MWTransferText) && [action isEqual:@"putText"]) {
        NSString *text = MWDecodeText(request[@"data"]);
        if (text && _write(text))
            reply[@"action"] = @"ok";
    } else if (!_token && (flags & MWTransferText) && [action isEqual:@"getText"]) {
        NSData *text = MWTextBytes(_read());
        if (text) {
            reply[@"action"] = @"text";
            reply[@"data"] = [text base64EncodedStringWithOptions:0];
        }
    } else if (!(flags & MWTransferFiles) || [action isEqual:@"cancel"]) {
        [self reset];
    } else if (!_token && [action isEqual:@"offer"]) {
        int fd = openBox(_home, NO);
        if (fd >= 0) {
            NSString *file = selection(fd);
            if (MWFileInfo(fd, file, &_offered) && _offered.st_uid == geteuid()) {
                _name = file;
                _token = token;
                _expires = time + MWTransferLifetime;
                reply[@"action"] = @"offer";
                reply[@"name"] = file;
                reply[@"size"] = @(_offered.st_size);
            }
            close(fd);
        }
    } else if (_token && !_upload && [action isEqual:@"getFile"]) {
        int fd = openBox(_home, NO);
        if (fd >= 0) {
            NSData *data = [selection(fd) isEqual:_name] ? MWReadFile(fd, _name, _offered) : nil;
            if (data) {
                reply[@"action"] = @"file";
                reply[@"data"] = [data base64EncodedStringWithOptions:0];
            }
            close(fd);
        }
        [self reset];
    } else if (!_token && [action isEqual:@"begin"] && MWTransferName(request[@"name"]) &&
               MWUnsigned(request[@"size"], MWFileLimit) && [request[@"size"] unsignedIntegerValue]) {
        _token = token;
        _name = request[@"name"];
        _size = [request[@"size"] unsignedIntegerValue];
        _upload = [NSMutableData dataWithCapacity:_size];
        _expires = time + MWTransferLifetime;
        reply[@"action"] = @"next";
        reply[@"offset"] = @0;
    } else if (_upload && [action isEqual:@"part"] && MWUnsigned(request[@"offset"], _size) &&
               [request[@"offset"] unsignedIntegerValue] == _upload.length) {
        NSUInteger expected = MIN(MWPartSize, _size - _upload.length);
        NSData *data = MWDecode(request[@"data"], expected);
        if (data.length == expected) {
            [_upload appendData:data];
            if (_upload.length < _size) {
                reply[@"action"] = @"next";
                reply[@"offset"] = @(_upload.length);
                return reply;
            }
            int fd = openBox(_home, YES);
            if (fd >= 0) {
                if (MWCreateFile(fd, _name, _upload))
                    reply[@"action"] = @"ok";
                close(fd);
            }
        }
        [self reset];
    } else {
        [self reset];
    }
    return reply;
}
@end
