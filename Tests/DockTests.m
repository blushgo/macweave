#import "Dock.h"
#import "DockPipe.h"
#include <assert.h>
#include <sys/stat.h>

// Same pipes and lifecycle as a real slot. No NSApplication or WindowServer.
static int fixture(void) {
    alarm(12); // Prevent a broken fixture from leaking a child after a failed assertion.
    struct stat pipe;
    if (fstat(STDIN_FILENO, &pipe) != 0 || !S_ISFIFO(pipe.st_mode))
        return 2;
    NSDictionary *info = MWReadDockIdentity(STDIN_FILENO);
    if (info.count != 2 || ![info[@"app"] isEqual:@"测试应用"] ||
        ![@[ @"com.test.app", @"com.test.icon", @"" ] containsObject:info[@"bundle"]])
        return 3;
    if ([info[@"bundle"] isEqual:@"com.test.icon"]) {
        NSData *image = MWReadDockPixels(STDIN_FILENO);
        if (image.length != MWDockBytes)
            return 7;
        for (NSUInteger i = 0; i < image.length; i++)
            if (((const uint8_t *)image.bytes)[i] != (i & 255))
                return 8;
    }
    if (write(STDOUT_FILENO, "A", 1) != 1)
        return 4;
    char byte;
    while (read(STDIN_FILENO, &byte, 1) == 1) {
        if (byte == 'Q')
            return 0;
        if (write(STDOUT_FILENO, &byte, 1) != 1)
            return 5;
    }
    return 0;
}
static NSURL *bundleForExecutable(NSURL *exe) {
    return exe.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
}
static void waitFor(BOOL (^ready)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!ready() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    assert(ready());
}
static NSTask *helper(MWDock *dock, NSString *key) {
    return [[dock valueForKey:@"entries"][key] valueForKey:@"task"];
}
static void sendEvent(NSTask *task, NSString *event) {
    NSPipe *pipe = task.standardInput;
    assert([pipe.fileHandleForWriting writeData:[event dataUsingEncoding:NSUTF8StringEncoding] error:nil]);
}
static NSDictionary *row(int window, int pid, NSString *bundle) {
    return @{@"id" : @(window), @"pid" : @(pid), @"bundle" : bundle, @"app" : @"测试应用",
             @"title" : @"private file.txt", @"ax" : @YES};
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if ([[NSString stringWithUTF8String:argv[0]].lastPathComponent isEqual:@"MacWeaveDock"]) {
            int result = fixture();
            MWRemoveDockCopy(bundleForExecutable([NSURL fileURLWithPath:@(argv[0])]));
            return result;
        }
        NSURL *folder = [NSURL fileURLWithPath:@"build/DockFixtures"];
        if (argc == 2 && !strcmp(argv[1], "--abrupt-exit")) {
            // Exit without invoking reset or ARC destruction of the manager.
            __attribute__((objc_precise_lifetime)) MWDock *driver =
                [[MWDock alloc] initWithHelpers:folder pick:^(pid_t pid, NSNumber *window, NSNumber *owner) {
                    dprintf(STDOUT_FILENO, "%d", pid);
                    _exit(0);
                }];
            [driver update:@[row(10, 3, @"com.test.app")] front:@10];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];
            return 6;
        }
        NSMutableDictionary *events = [NSMutableDictionary dictionary];
        MWDock *dock = [[MWDock alloc] initWithHelpers:folder pick:^(pid_t pid, NSNumber *window, NSNumber *owner) {
            events[@(pid)] = @[window, owner];
        }];
        for (NSString *invalid in @[@"../escape", @".hidden", @" : ", @"\n", @"nested/name", @"ab\u202Ecd"])
            assert([MWDockName(invalid, @"safe") isEqual:@"safe"]);
        dock.peerName = @"Test Mac";
        NSDictionary *a = row(10, 3, @"com.test.app"), *b = row(11, 4, @"com.test.app");
        NSDictionary *other = row(12, 5, @"../forbidden");
        NSDictionary *unavailable = @{@"id" : @13, @"pid" : @6, @"ax" : @NO};
        [dock update:@[a, b, other, unavailable] front:@11];
        NSTask *first = helper(dock, @"b:com.test.app"), *second = helper(dock, @"p:5");
        assert(first && second && ![first.executableURL isEqual:second.executableURL]);
        NSURL *copy = bundleForExecutable(first.executableURL);
        assert([copy.lastPathComponent isEqual:@"测试应用 · Test Mac.app"]);
        assert([[dock valueForKey:@"entries"] count] == 2);
        waitFor(^BOOL{ return events.count == 2; });
        NSNumber *pid = @(first.processIdentifier);
        assert(([events[pid] isEqual:@[ @11, @4 ]]));
        assert(([events[@(second.processIdentifier)] isEqual:@[ @12, @5 ]]));
        [dock update:@[b, a, other] front:@10];
        [dock update:@[a, b, other] front:@12];
        assert(first == helper(dock, @"b:com.test.app"));
        sendEvent(first, @"A");
        waitFor(^BOOL{ return [events[pid][0] isEqual:@10]; });
        NSMutableDictionary *mini = [a mutableCopy];
        mini[@"mini"] = @YES;
        [dock update:@[mini, b] front:@0];
        sendEvent(first, @"A");
        waitFor(^BOOL{ return !second.running && [events[pid][0] isEqual:@11]; });
        assert(second.terminationStatus == 0);
        [dock update:@[mini] front:@0];
        sendEvent(first, @"A");
        waitFor(^BOOL{ return [events[pid][0] isEqual:@10]; });
        sendEvent(first, @"Q");
        waitFor(^BOOL{ return !helper(dock, @"b:com.test.app"); });
        assert(![NSFileManager.defaultManager fileExistsAtPath:copy.path]);
        [dock update:@[a] front:@10];
        assert(!helper(dock, @"b:com.test.app")); // No respawn after manual Quit.
        [dock reset];
        [events removeAllObjects];
        [dock update:@[a] front:@10];
        NSTask *fresh = helper(dock, @"b:com.test.app");
        assert(fresh && fresh != first);
        [dock reset]; // Discard any in-flight activation.
        waitFor(^BOOL{ return !fresh.running; });
        assert(!events.count && fresh.terminationStatus == 0);
        NSMutableArray *requests = [NSMutableArray array];
        dock.requestIcon = ^(NSDictionary *d) { [requests addObject:d]; };
        NSDictionary *icon = row(75, 13, @"com.test.icon");
        [dock update:@[icon] front:@75];
        [dock update:@[icon] front:@75];
        assert(requests.count == 1);
        NSDictionary *q = requests.firstObject;
        assert(q.count == 4 && [q[@"op"] isEqual:@"dockIcon"] && [q[@"id"] isEqual:@75] && [q[@"pid"] isEqual:@13]);
        NSTask *imageTask = helper(dock, @"b:com.test.icon");
        NSMutableData *pixels = [NSMutableData dataWithLength:MWDockBytes];
        for (NSUInteger i = 0; i < pixels.length; i++)
            ((uint8_t *)pixels.mutableBytes)[i] = i & 255;
        NSString *rgba = [pixels base64EncodedStringWithOptions:0];
        [dock receiveIcon:@{@"token" : q[@"token"], @"rgba" : @"bad"}];
        [dock receiveIcon:@{@"token" : NSUUID.UUID.UUIDString, @"rgba" : rgba}];
        [dock receiveIcon:@{@"token" : q[@"token"], @"rgba" : rgba}];
        waitFor(^BOOL{ return events[@(imageTask.processIdentifier)] != nil; });
        [dock reset];
        waitFor(^BOOL{ return !imageTask.running; });
        assert(imageTask.terminationStatus == 0);
        assert(![NSFileManager.defaultManager fileExistsAtPath:bundleForExecutable(imageTask.executableURL).path]);
        NSTask *driver = [NSTask new];
        driver.executableURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[0]]];
        driver.arguments = @[ @"--abrupt-exit" ];
        NSPipe *report = [NSPipe pipe];
        driver.standardOutput = report;
        assert([driver launchAndReturnError:nil]);
        waitFor(^BOOL{ return !driver.running; });
        assert(driver.terminationStatus == 0);
        NSData *result = [report.fileHandleForReading readDataToEndOfFile];
        pid_t child = [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding].intValue;
        assert(child > 1);
        // Signal zero only tests whether our own fixture still exists.
        waitFor(^BOOL{ return kill(child, 0) < 0 && errno == ESRCH; });
        puts("OK: named Dock copies, icon pipe, grouping, focus, restore, Quit and abrupt parent exit.");
    }
    return 0;
}
