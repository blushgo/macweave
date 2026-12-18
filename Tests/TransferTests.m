#import "TransferServer.h"
#include <assert.h>

static NSUInteger reads, writes;
static NSString *paste;
static MWTransferServer *server;
static NSString *token;
static double clockTime;
static NSURL *home;

static void reset(void) {
    token = NSUUID.UUID.UUIDString;
    server = [[MWTransferServer alloc] initWithHome:home
                                               read:^NSString *{
                                                   reads++;
                                                   return paste;
                                               }
                                              write:^BOOL(NSString *value) {
                                                  writes++;
                                                  paste = value;
                                                  return YES;
                                              }];
}
static NSDictionary *sendRequest(NSString *action, NSDictionary *fields, NSUInteger flags) {
    NSMutableDictionary *d = [@{@"op" : @"transfer", @"token" : token, @"action" : action} mutableCopy];
    if (fields)
        [d addEntriesFromDictionary:fields];
    NSData *packet = message(d);
    assert(packet.length && packet.length <= MWMaxCommandBytes + sizeof(MWHeader));
    NSRange body = NSMakeRange(sizeof(MWHeader), packet.length - sizeof(MWHeader));
    NSDictionary *request = decodeMessage([packet subdataWithRange:body]);
    NSDictionary *reply = [server handle:request allowed:flags time:clockTime];
    assert([reply[@"event"] isEqual:@"transfer"] && [reply[@"token"] isEqual:token]);
    assert(message(reply).length);
    return reply;
}
static void checkText(void) {
    paste = @"中文\nEnglish";
    NSString *encoded = [MWTextBytes(paste) base64EncodedStringWithOptions:0];
    assert([sendRequest(@"getText", nil, 0)[@"action"] isEqual:@"error"]);
    NSDictionary *fields = @{@"data" : encoded};
    assert([sendRequest(@"putText", fields, MWTransferFiles)[@"action"] isEqual:@"error"]);
    assert(!reads && !writes);
    for (id value in @[@"", @"", @"AA==", @"//8=", @"abc", @"?", @123, NSNull.null]) {
        NSDictionary *bad = @{@"data" : value};
        assert([sendRequest(@"putText", bad, MWTransferText)[@"action"] isEqual:@"error"]);
    }
    assert(!writes);
    assert([sendRequest(@"getText", nil, MWTransferText)[@"data"] isEqual:encoded]);
    paste = nil;
    assert([sendRequest(@"putText", fields, MWTransferText)[@"action"] isEqual:@"ok"]);
    assert([paste isEqual:@"中文\nEnglish"]);
    assert(reads == 1 && writes == 1);
    paste = [@"" stringByPaddingToLength:MWTextLimit withString:@"a" startingAtIndex:0];
    assert(MWTextBytes(paste).length == MWTextLimit);
    paste = [paste stringByAppendingString:@"中"];
    assert([sendRequest(@"getText", nil, MWTransferText)[@"action"] isEqual:@"error"]);
    assert(!MWTextBytes(@"a\0b"));
}
static NSString *begin(id name, id size, NSUInteger flags) {
    return sendRequest(@"begin", @{@"name" : name, @"size" : size}, flags)[@"action"];
}
static NSString *part(NSUInteger offset, NSData *body, NSUInteger flags) {
    NSDictionary *fields = @{@"offset" : @(offset), @"data" : [body base64EncodedStringWithOptions:0]};
    return sendRequest(@"part", fields, flags)[@"action"];
}
static void checkCancellation(void) {
    for (id bad in @[@"", @"/x", @"..", @".hidden", @"../n", @"a:b", @"n\\x", @" bad", @"a\nb", @"a\0b",
                     @"b\u202ec", @"a\u2028b", @72, NSNull.null])
        assert([begin(bad, @1, MWTransferFiles) isEqual:@"error"]);
    assert(!MWTransferName([@"" stringByPaddingToLength:61 withString:@"字" startingAtIndex:0]));
    for (id bad in @[@0, @YES, @-1, @0.75, @(MWFileLimit + 1), @"1", NSNull.null])
        assert([begin(@"test", bad, MWTransferFiles) isEqual:@"error"]);
    assert([begin(@"test", @1, MWTransferText) isEqual:@"error"]);
    NSData *one = [NSData dataWithBytes:"x" length:1];
    for (int i = 0; i < 6; i++) {
        assert([begin(@"test", @1, MWTransferFiles) isEqual:@"next"]);
        switch (i) {
        case 0:
            clockTime += MWTransferLifetime;
            break;
        case 1:
            sendRequest(@"cancel", nil, 0);
            break;
        case 2:
            reset(); // Host drops the server on disconnect or lock.
            break;
        case 3:
            assert([part(1, one, MWTransferFiles) isEqual:@"error"]);
            break;
        case 4:
            assert([part(0, one, 0) isEqual:@"error"]);
            break;
        case 5:
            assert([part(0, [NSMutableData dataWithLength:2], MWTransferFiles) isEqual:@"error"]);
            break;
        }
        assert([part(0, one, MWTransferFiles) isEqual:@"error"]);
    }
    assert(![NSFileManager.defaultManager fileExistsAtPath:[home.path stringByAppendingPathComponent:@"MacWeave"]]);
}
static void checkFiles(void) {
    NSMutableData *all = [NSMutableData dataWithLength:MWFileLimit];
    memset(all.mutableBytes, 255, MWFileLimit);
    NSString *name = @"文件.bin";
    assert([begin(name, @(all.length), MWTransferFiles) isEqual:@"next"]);
    for (NSUInteger offset = 0; offset < all.length; offset += MWPartSize) {
        NSData *chunk = [all subdataWithRange:NSMakeRange(offset, MWPartSize)];
        NSString *expected = offset + MWPartSize < all.length ? @"next" : @"ok";
        assert([part(offset, chunk, MWTransferFiles) isEqual:expected]);
    }
    NSURL *base = [home URLByAppendingPathComponent:@"MacWeave"];
    NSURL *inbox = [base URLByAppendingPathComponent:@"Inbox"];
    NSURL *outbox = [base URLByAppendingPathComponent:@"Outbox"];
    int fd = MWOpenDirectory(inbox);
    struct stat info;
    assert(MWFileInfo(fd, name, &info) && (info.st_mode & 0777) == 0600);
    assert([MWReadFile(fd, name, info) isEqual:all]);
    assert([begin(name, @1, MWTransferFiles) isEqual:@"next"]);
    NSData *one = [NSData dataWithBytes:"x" length:1];
    assert([part(0, one, MWTransferFiles) isEqual:@"error"]);
    assert([MWReadFile(fd, name, info) isEqual:all]);
    assert(!symlinkat(name.fileSystemRepresentation, fd, "link"));
    assert(!MWFileInfo(fd, @"link", &info));
    assert(!MWCreateFile(fd, @"link", one));
    assert(!mkdirat(fd, "folder", 0700));
    assert(!MWFileInfo(fd, @"folder", &info));
    assert(!linkat(fd, name.fileSystemRepresentation, fd, "hard", 0));
    assert(!MWFileInfo(fd, name, &info));
    close(fd);
    assert(!symlink(inbox.fileSystemRepresentation, outbox.fileSystemRepresentation));
    assert(MWOpenDirectory(outbox) < 0);
    assert([sendRequest(@"offer", nil, MWTransferFiles)[@"action"] isEqual:@"error"]);
    assert(!unlink(outbox.fileSystemRepresentation));
    assert(!mkdir(outbox.fileSystemRepresentation, 0700));
    fd = MWOpenDirectory(outbox);
    assert(MWCreateFile(fd, name, all));
    assert([sendRequest(@"getFile", nil, MWTransferFiles)[@"action"] isEqual:@"error"]);
    assert([sendRequest(@"offer", nil, MWTransferFiles)[@"name"] isEqual:name]);
    NSDictionary *reply = sendRequest(@"getFile", nil, MWTransferFiles);
    assert([MWDecode(reply[@"data"], MWFileLimit) isEqual:all]);
    assert([sendRequest(@"offer", nil, MWTransferFiles)[@"name"] isEqual:name]);
    assert(!unlinkat(fd, name.fileSystemRepresentation, 0));
    assert(MWCreateFile(fd, name, one));
    assert([sendRequest(@"getFile", nil, MWTransferFiles)[@"action"] isEqual:@"error"]);
    assert(MWCreateFile(fd, @"other", one));
    assert([sendRequest(@"offer", nil, MWTransferFiles)[@"action"] isEqual:@"error"]);
    close(fd);
}
int main(void) {
    @autoreleasepool {
        char path[] = "build/TransferTests-XXXXXX";
        assert(mkdtemp(path));
        home = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path] isDirectory:YES].absoluteURL;
        reset();
        checkText();
        checkCancellation();
        checkFiles();
        assert([NSFileManager.defaultManager removeItemAtURL:home error:nil]);
        puts("OK: manual transfers, mock clipboard, session cancellation and bounded file boxes.");
    }
    return 0;
}
