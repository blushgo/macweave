#import "Link.h"
#import "Endpoint.h"
#import "Preferences.h"
#import "Decoder.h"
#import "Login.h"
#include <sys/ioctl.h>

@implementation Link {
    NSTask *ssh;
    NSPipe *input, *output, *diagnostic;
    dispatch_queue_t writer;
    atomic_bool closed, inputPaused;
    atomic_int backlog;
    atomic_uint inputGeneration;
    uint32_t loginEpoch;
    double idr;
}
- (void)openEndpoint:(MWEndpoint *)endpoint syncWindows:(BOOL)enabled {
    writer = dispatch_queue_create("macweave.ssh.input", DISPATCH_QUEUE_SERIAL);
    ssh = [NSTask new];
    ssh.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ssh"];
    ssh.arguments = endpoint.sshArguments;
    input = [NSPipe pipe];
    output = [NSPipe pipe];
    ssh.standardInput = input;
    ssh.standardOutput = output;
    diagnostic = [NSPipe pipe];
    ssh.standardError = diagnostic;
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"LC_ALL"] = @"C";
    ssh.environment = env;
    if (![ssh launchAndReturnError:nil]) {
        [_delegate linkFailed:@"无法启动系统 SSH 客户端"];
        return;
    }
    [self post:@{@"op" : @"hello", @"v" : @(MWProtocolVersion), @"waitForUnlock" : @YES, @"loginView" : @YES,
                 @"loginVideo" : @YES, @"syncWindows" : @(enabled), @"profile" : self.profile ?: MWDefaultVideoProfile(),
                 @"viewer" : NSProcessInfo.processInfo.hostName ?: @""}];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        [self read:endpoint];
    });
}
- (void)keyframe {
    if (now() - idr < .5)
        return;
    idr = now();
    [self post:@{@"op" : @"idr"}];
}
- (void)read:(MWEndpoint *)endpoint {
    BOOL first = YES;
    int fd = output.fileHandleForReading.fileDescriptor;
    Decoder *decoder = [Decoder new];
    __weak Link *weak = self;
    decoder.deliver = ^(MWHeader h, CMSampleBufferRef s) {
        Link *c = weak;
        if (!c || c->closed || c->backlog > 4)
            return;
        if (s)
            CFRetain(s);
        atomic_fetch_add(&c->backlog, 1);
        dispatch_async(dispatch_get_main_queue(), ^{
            atomic_fetch_sub(&c->backlog, 1);
            if (!c->closed) {
                if (s || h.kind == MWLoginVideo)
                    [c.delegate present:s header:h];
                else
                    [c keyframe];
            }
            if (s)
                CFRelease(s);
        });
    };
    while (!closed) {
        @autoreleasepool {
            MWHeader h = {0};
            if (!ioRead(fd, &h, sizeof h) || !validHeader(h))
                break;
            NSMutableData *d = [NSMutableData dataWithLength:h.count];
            if (!ioRead(fd, d.mutableBytes, h.count))
                break;
            if (h.kind == MWVideo || h.kind == MWLoginVideo) {
                if (![decoder decode:d header:h])
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (h.kind == MWLoginVideo && !self->closed)
                            [self.delegate present:NULL header:h];
                        else if (!self->closed)
                            [self keyframe];
                    });
            } else if (h.kind == MWPreview) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!self->closed)
                        [self.delegate preview:d header:h];
                });
            } else {
                NSDictionary *m = decodeMessage(d);
                if (!m)
                    break;
                NSString *binding = nil;
                if (first && [m[@"event"] isEqual:@"hello"]) {
                    int available = 0;
                    NSFileHandle *errors = diagnostic.fileHandleForReading;
                    if (ioctl(errors.fileDescriptor, FIONREAD, &available) == 0 && available > 0 && available <= 16384)
                        binding = [endpoint unlockBindingForDiagnostics:[errors readDataOfLength:available]];
                }
                first = NO;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!self->closed) {
                        if (binding)
                            self->_unlockBinding = [binding copy];
                        [self.delegate receive:m];
                    }
                });
            }
        }
    }
    if (closed)
        return;
    NSString *reason = @"连接已中断，请检查网络和远程 Mac 的登录状态";
    if (!ssh.running) {
        NSData *error = [diagnostic.fileHandleForReading readDataOfLength:4096];
        NSString *s = [[NSString alloc] initWithData:error encoding:NSUTF8StringEncoding] ?: @"";
        if ([s containsString:@"Host key verification failed"] || [s containsString:@"IDENTIFICATION HAS CHANGED"])
            reason = @"SSH 主机身份校验失败，请先核对远程 Mac 的指纹";
        else if ([s containsString:@"Permission denied"])
            reason = @"请检查与远程 Mac 的 SSH 密钥配对";
        else if ([s containsString:@"No route to host"] || [s containsString:@"Operation not permitted"] ||
                 [s containsString:@"Network is unreachable"])
            reason = @"请检查本机的本地网络权限和网络连接";
        else if ([s containsString:@"No such file"])
            reason = @"请在远端安装 MacWeave Host";
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->closed)
            [self.delegate linkFailed:reason];
    });
}
- (void)pauseInput {
    inputPaused = YES;
}
// The interactive viewer and read-only preview share this link's ordered decoder.
- (uint32_t)nextLoginEpoch {
    if (!++loginEpoch)
        ++loginEpoch;
    return loginEpoch;
}
- (void)post:(NSDictionary *)msg {
    NSString *op = msg[@"op"];
    if (closed || !writer || !MWCanPost(inputPaused, op))
        return;
    if ([op isEqual:@"loginEnd"])
        atomic_fetch_add(&inputGeneration, 1);
    unsigned generation = inputGeneration;
    NSData *d = message(msg);
    if (!d || d.length > MWMaxCommandBytes + sizeof(MWHeader))
        return;
    dispatch_async(writer, ^{
        if (self->closed || !MWCanPost(self->inputPaused, op) ||
            (generation != self->inputGeneration && [op isEqual:@"loginPress"]))
            return;
        if (!ioWrite(self->input.fileHandleForWriting.fileDescriptor, d.bytes, d.length)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->closed)
                    [self.delegate linkFailed:@"无法发送控制消息"];
            });
        }
    });
}
- (void)close {
    if (atomic_exchange(&closed, true))
        return;
    if (writer)
        dispatch_async(writer, ^{
            [self->input.fileHandleForWriting closeFile];
        });
    NSTask *job = ssh;
    if (job.running)
        later(.8, ^{
            if (job.running)
                [job terminate];
        });
}
@end
