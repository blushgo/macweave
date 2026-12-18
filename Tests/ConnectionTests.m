#import "Endpoint.h"
#import "Bridge.h"
#include <assert.h>
#include <unistd.h>

static MWEndpoint *endpoint(id user, id source, id remote) {
    return [[MWEndpoint alloc] initWithUser:user source:source address:remote];
}

static void testAddresses(void) {
    NSString *local = @"192.0.2.1", *remote = @"192.0.2.2";
    for (id bad in @[ @"", @"-bad", @"u@host", @"a b", @"user\n", @123, NSNull.null ])
        assert(!endpoint(bad, local, remote));
    for (id bad in @[
             @"", @"0.0.0.0", @"127.0.0.1", @"224.0.0.1", @"192.0.2.300", @"host.local", @"192.0.2.9\0x", @"::1",
             @123, NSNull.null
         ]) {
        assert(!endpoint(@"user", bad, remote));
        assert(!endpoint(@"user", local, bad));
    }
    assert(!endpoint(@"user", local, local));
    MWEndpoint *e = endpoint(@"guest_1", local, remote);
    NSArray *args = e.sshArguments;
    assert(args.count > 3 && [args[1] isEqual:@"-b"] && [args[2] isEqual:local]);
    assert([args[args.count - 2] isEqual:@"guest_1@192.0.2.2"]);
    assert([args.lastObject
        isEqual:@"exec \"$HOME/Applications/MacWeave Host.app/Contents/MacOS/MacWeaveHost\" --bridge"]);
    for (NSString *required in @[
             @"BatchMode=yes", @"StrictHostKeyChecking=yes", @"ClearAllForwardings=yes", @"ForwardAgent=no",
             @"ForwardX11=no", @"ControlPath=none", @"ProxyCommand=none", @"FingerprintHash=sha256",
             @"VerifyHostKeyDNS=no", @"LogVerbose=sshconnect.c:verify_host_key():*"
         ])
        assert([args containsObject:required]);
}

static void testBinding(void) {
    NSString *src = @"192.0.2.1", *dst = @"192.0.2.2";
    MWEndpoint *selected = endpoint(@"guest", src, dst);
    NSString *line = @"debug1: sshconnect.c:verify_host_key():123 (bin=/usr/bin/ssh, pid=98): "
                     @"Server host key: ssh-ed25519 SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\r\n";
    NSData *trace = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSString *binding = [selected unlockBindingForDiagnostics:trace];
    assert(binding.length == 44);
    for (MWEndpoint *other in @[ endpoint(@"other", src, dst), endpoint(@"guest", @"192.0.2.3", dst),
                                 endpoint(@"guest", src, @"192.0.2.3") ])
        assert(![binding isEqual:[other unlockBindingForDiagnostics:trace]]);
    for (NSString *invalid in @[ @"", [line stringByAppendingString:line], [@"noise\n" stringByAppendingString:line],
                                 [line stringByReplacingOccurrencesOfString:@"SHA256:" withString:@"MD5:"] ])
        assert(![selected unlockBindingForDiagnostics:[invalid dataUsingEncoding:NSUTF8StringEncoding]]);
    NSString *other = [line stringByReplacingOccurrencesOfString:@"SHA256:A" withString:@"SHA256:B"];
    NSString *rotated = [selected unlockBindingForDiagnostics:[other dataUsingEncoding:NSUTF8StringEncoding]];
    assert(rotated && ![rotated isEqual:binding]);
}

static void testSettings(NSURL *folder) {
    NSURL *url = [folder URLByAppendingPathComponent:@"MacWeave/Endpoint.plist"];
    assert(![MWEndpoint readFromURL:url]);
    MWEndpoint *e = endpoint(@"guest", @"192.0.2.1", @"192.0.2.2");
    assert([e writeToURL:url error:nil]);
    assert([[MWEndpoint readFromURL:url].sshArguments isEqual:e.sshArguments]);
    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    NSDictionary *expected = @{@"User" : e.user, @"Source" : e.source, @"Address" : e.address};
    assert([stored isEqual:expected]);
    assert([@{@"User" : e.user} writeToURL:url error:nil]);
    assert(![MWEndpoint readFromURL:url]);
}

static void testChannel(void) {
    assert(validSessionToken(@"MacWeave-a37Zq9"));
    assert(!validSessionToken(@"MacWeave-a37Zq"));
    assert(!validSessionToken(@"MacWeave-a37Zq98"));
    assert(!validSessionToken(@"MacWeave-../abc"));
    assert(!validSessionToken(@"MacWeave-12345/"));
    assert(!validSessionToken(@"OtherApp-123456"));
    assert(sessionChannel(@"../", NO) == -1);
}

int main(void) {
    @autoreleasepool {
        testAddresses();
        testBinding();
        testChannel();
        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"MacWeave-XXXXXX"];
        char *path = strdup(temp.fileSystemRepresentation);
        assert(path && mkdtemp(path));
        NSURL *folder = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
        free(path);
        assert(validSessionToken(folder.lastPathComponent));
        testSettings(folder);
        assert([NSFileManager.defaultManager removeItemAtURL:folder error:nil]);
        puts("OK: endpoint validation, saved fields, SSH policy, host command and session names.");
        return 0;
    }
}
