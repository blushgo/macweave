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
        ![@[ @"com.test.app", @"" ] containsObject:info[@"bundle"]])
        return 3;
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
        if ([[NSString stringWithUTF8String:argv[0]].lastPathComponent isEqual:@"MacWeaveDock"])
            return fixture();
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
        NSDictionary *a = row(10, 3, @"com.test.app"), *b = row(11, 4, @"com.test.app");
        NSDictionary *other = row(12, 5, @"../forbidden");
        NSDictionary *unavailable = @{@"id" : @13, @"pid" : @6, @"ax" : @NO};
        [dock update:@[a, b, other, unavailable] front:@11];
        NSTask *first = helper(dock, @"b:com.test.app"), *second = helper(dock, @"p:5");
        assert(first && second && ![first.executableURL isEqual:second.executableURL]);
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
        puts("OK: distinct Dock entries, grouping, focus, restore, metadata, Quit and abrupt parent exit.");
    }
    return 0;
}
