#import "Bridge.h"
#import "Wire.h"
#import "Platform.h"
#include <sys/file.h>
#include <limits.h>

// The SSH process runs this relay. Launch Services starts the GUI app so its macOS
// permissions apply. There is no network or named-socket listener and no session file.
static NSString *cacheRoot(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
}
// The suffix matches the six random characters produced by mkdtemp.
static NSString *const prefix = @"MacWeave-";
BOOL validSessionToken(NSString *token) {
    if (![token hasPrefix:prefix] || token.length != prefix.length + 6)
        return NO;
    NSCharacterSet *allowed = [NSCharacterSet
        characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"];
    return [token rangeOfCharacterFromSet:allowed.invertedSet options:0 range:NSMakeRange(prefix.length, 6)]
               .location == NSNotFound;
}
static NSString *channelPath(NSString *token) {
    return validSessionToken(token) ? [cacheRoot() stringByAppendingPathComponent:token] : nil;
}
static int fifo(NSString *root, NSString *name, int flags) {
    struct stat s;
    if (!root || lstat(root.fileSystemRepresentation, &s) || !S_ISDIR(s.st_mode) || s.st_uid != getuid() ||
        (s.st_mode & 077))
        return -1;
    NSString *p = [root stringByAppendingPathComponent:name];
    int f = open(p.fileSystemRepresentation, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (f < 0)
        return -1;
    if (fstat(f, &s) || !S_ISFIFO(s.st_mode) || s.st_uid != getuid() || (s.st_mode & 077)) {
        close(f);
        return -1;
    }
    return f;
}
int sessionChannel(NSString *token, BOOL output) {
    int f = fifo(channelPath(token), output ? @"frames" : @"input", output ? O_WRONLY : O_RDONLY);
    if (f >= 0 && !output)
        fcntl(f, F_SETFL, fcntl(f, F_GETFL) & ~O_NONBLOCK);
    return f;
}
static BOOL copyChunk(int from, int to) {
    uint8_t buffer[65536];
    ssize_t n = read(from, buffer, sizeof(buffer));
    if (n < 0 && (errno == EINTR || errno == EAGAIN))
        return YES;
    return n > 0 && ioWrite(to, buffer, (size_t)n);
}
int relay(void) {
    umask(077);
    NSString *bundle = NSBundle.mainBundle.bundlePath;
    if (![bundle.pathExtension isEqual:@"app"])
        return 61;
    char tmp[PATH_MAX];
    if (strlcpy(tmp,
                [[cacheRoot() stringByAppendingPathComponent:[prefix stringByAppendingString:@"XXXXXX"]]
                    fileSystemRepresentation],
                sizeof(tmp)) >= sizeof(tmp) ||
        !mkdtemp(tmp))
        return 62;
    NSString *folder = [NSString stringWithUTF8String:tmp], *token = folder.lastPathComponent;
    NSString *a = [folder stringByAppendingPathComponent:@"input"],
             *b = [folder stringByAppendingPathComponent:@"frames"];
    int input = -1, output = -1, result = 63;
    @try {
        if (!channelPath(token) || mkfifo(a.fileSystemRepresentation, 0600) ||
            mkfifo(b.fileSystemRepresentation, 0600))
            return 64;
        input = fifo(folder, @"input", O_RDWR);
        output = fifo(folder, @"frames", O_RDWR);
        if (input < 0 || output < 0)
            return 65;
        NSTask *app = [NSTask new];
        app.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
        app.arguments = @[ @"-g", @"-n", @"-W", bundle, @"--args", @"--session", token ];
        app.standardInput = NSFileHandle.fileHandleWithNullDevice;
        app.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        app.standardError = NSFileHandle.fileHandleWithNullDevice;
        if (![app launchAndReturnError:nil])
            return 66;
        struct pollfd f[2] = {{STDIN_FILENO, POLLIN, 0}, {output, POLLIN, 0}};
        double alive = now();
        while (now() - alive < 18) {
            int n = poll(f, 2, 250);
            if (n < 0 && errno == EINTR)
                continue;
            if (n < 0)
                break;
            if (f[0].revents && !copyChunk(0, input))
                break;
            if (f[1].revents) {
                if (!copyChunk(output, 1))
                    break;
                alive = now();
            } else if (!app.running)
                break;
        }
        result = 0;
    } @finally {
        if (input >= 0)
            close(input);
        if (output >= 0)
            close(output);
        unlink(a.fileSystemRepresentation);
        unlink(b.fileSystemRepresentation);
        rmdir(tmp);
    }
    return result;
}
// One active viewer per logged-in session. Closing the file descriptor releases the lock.
int claimSession(void) {
    int f = open([[cacheRoot() stringByAppendingPathComponent:@"io.github.blushgo.macweave.session.lock"]
                     fileSystemRepresentation],
                 O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (f < 0)
        return -1;
    if (flock(f, LOCK_EX | LOCK_NB)) {
        close(f);
        return -1;
    }
    return f;
}
