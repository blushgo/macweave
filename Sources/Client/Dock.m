#import "Dock.h"
#import "DockPipe.h"
#include <fcntl.h>

BOOL MWDockEnabled(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"HideRemoteAppsInDock"];
}
void MWSetDockEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"HideRemoteAppsInDock"];
}

@interface MWDockEntry : NSObject
@property(strong) NSTask *task;
@property(strong) NSNumber *window, *owner;
@property(copy) NSString *iconToken;
@end
@implementation MWDockEntry
@end

static NSString *bundleID(NSDictionary *row) {
    NSString *s = row[@"bundle"];
    if (![s isKindOfClass:NSString.class] || !s.length || s.length > 255)
        return @"";
    NSCharacterSet *valid = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"];
    return [s rangeOfCharacterFromSet:valid.invertedSet].location == NSNotFound ? s : @"";
}

// Dock takes the title from the bundle's filename, not the process name.
// Copy only a bundled, signed slot. Never mutate the executable or Info.plist.
static NSURL *namedCopy(NSURL *source, NSString *name, NSString *peer) {
    char path[PATH_MAX];
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"MacWeaveDock-XXXXXX"];
    if (strlcpy(path, pattern.fileSystemRepresentation, sizeof path) >= sizeof path || !mkdtemp(path))
        return nil;
    NSURL *base = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
    NSString *label = [NSString stringWithFormat:@"%@ · %@.app", name, peer];
    NSURL *dest = [base URLByAppendingPathComponent:label isDirectory:YES];
    if (![NSFileManager.defaultManager copyItemAtURL:source toURL:dest error:nil]) {
        MWRemoveDockCopy(dest);
        return nil;
    }
    return dest;
}

// Prefer the frontmost window, then the last focused visible window of this
// application. Hidden or minimized windows are still available for restore.
static int preference(NSDictionary *row, NSNumber *front, MWDockEntry *old) {
    BOOL remembered = [row[@"id"] isEqual:old.window] && [row[@"pid"] isEqual:old.owner];
    BOOL visible = ![row[@"mini"] boolValue] && ![row[@"hidden"] boolValue];
    return ([row[@"id"] isEqual:front] ? 8 : 0) + (visible ? 4 : 0) +
           (remembered ? 2 : 0) + (![row[@"parent"] intValue] ? 1 : 0);
}

@implementation MWDock {
    NSURL *directory;
    MWDockPick activate;
    NSMutableDictionary<NSString *, MWDockEntry *> *entries;
    NSMutableIndexSet *available;
}
- (instancetype)initWithHelpers:(NSURL *)helpers pick:(MWDockPick)pick {
    self = [super init];
    if (self) {
        directory = helpers;
        activate = [pick copy];
        entries = [NSMutableDictionary dictionary];
        available = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(1, MW_DOCK_SLOTS)];
    }
    return self;
}
- (void)start:(MWDockEntry *)entry key:(NSString *)key row:(NSDictionary *)row {
    NSString *name = MWDockName(row[@"app"], @"远程应用");
    NSMutableData *info = [[NSJSONSerialization dataWithJSONObject:@{@"app" : name, @"bundle" : bundleID(row)}
                                                           options:0 error:nil] mutableCopy];
    if (!info || info.length >= 2048)
        return;
    [info appendBytes:"\n" length:1];
    NSUInteger slot = available.firstIndex;
    NSString *path = [NSString stringWithFormat:@"MWDock%lu.app", slot];
    NSURL *copy = namedCopy([directory URLByAppendingPathComponent:path], name, MWDockName(self.peerName, @"远程"));
    if (!copy)
        return;
    NSTask *task = [NSTask new];
    task.executableURL = [copy URLByAppendingPathComponent:@"Contents/MacOS/MacWeaveDock"];
    NSPipe *control = [NSPipe pipe], *events = [NSPipe pipe];
    task.standardInput = control;
    task.standardOutput = events;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak MWDock *weakSelf = self;
    __weak MWDockEntry *weakEntry = entry;
    task.terminationHandler = ^(NSTask *ended) {
        MWRemoveDockCopy(copy);
        events.fileHandleForReading.readabilityHandler = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            MWDock *manager = weakSelf;
            if (!manager)
                return;
            [manager->available addIndex:slot];
            // Keep the entry until the app disappears. A manual Quit or a bad
            // helper must not cause a relaunch loop on every catalogue refresh.
            weakEntry.task = nil;
        });
    };
    if (![task launchAndReturnError:nil]) {
        MWRemoveDockCopy(copy);
        return;
    }
    [available removeIndex:slot];
    entry.task = task;
    events.fileHandleForReading.readabilityHandler = ^(NSFileHandle *file) {
        NSData *data = file.availableData;
        if (!data.length) {
            file.readabilityHandler = nil;
            return;
        }
        if (((const uint8_t *)data.bytes)[0] != 'A')
            return;
        dispatch_async(dispatch_get_main_queue(), ^{
            MWDock *manager = weakSelf;
            MWDockEntry *target = weakEntry;
            if (manager && target && manager->entries[key] == target && target.task.running)
                manager->activate(target.task.processIdentifier, target.window, target.owner);
        });
    };
    if (![control.fileHandleForWriting writeData:info error:nil]) {
        [control.fileHandleForWriting closeAndReturnError:nil];
    } else if (self.requestIcon) {
        entry.iconToken = NSUUID.UUID.UUIDString;
        self.requestIcon(@{@"op" : @"dockIcon", @"id" : row[@"id"], @"pid" : row[@"pid"],
                           @"token" : entry.iconToken});
    }
}
- (void)receiveIcon:(NSDictionary *)packet {
    NSString *encoded = packet[@"rgba"];
    if (![encoded isKindOfClass:NSString.class] || encoded.length != (MWDockBytes + 2) / 3 * 4)
        return;
    for (MWDockEntry *entry in entries.allValues) {
        if (![entry.iconToken isEqual:packet[@"token"]] || !entry.task.running)
            continue;
        NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if (data.length != MWDockBytes)
            return;
        entry.iconToken = nil;
        NSPipe *pipe = entry.task.standardInput;
        int fd = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_DUPFD_CLOEXEC, 0);
        if (fd < 0)
            return;
        // A pipe can hold less than one icon. Never block the viewer's event loop.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSFileHandle *sink = [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
            [sink writeData:data error:nil];
            [sink closeFile];
        });
        return;
    }
}
- (void)remove:(NSString *)key {
    NSPipe *pipe = entries[key].task.standardInput;
    [entries removeObjectForKey:key];
    // Closing the only writer also works if the parent process crashes.
    [pipe.fileHandleForWriting closeAndReturnError:nil];
}
- (void)reset {
    for (NSString *key in entries.allKeys)
        [self remove:key];
}
- (void)dealloc {
    [self reset];
}
- (void)update:(NSArray<NSDictionary *> *)rows front:(NSNumber *)front {
    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    for (NSDictionary *row in rows) {
        if (![row[@"id"] isKindOfClass:NSNumber.class] || ![row[@"pid"] isKindOfClass:NSNumber.class] ||
            ![row[@"id"] unsignedIntValue] || [row[@"pid"] intValue] <= 0 ||
            (![row[@"ax"] boolValue] && ![row[@"otherSpace"] boolValue]))
            continue;
        NSString *identifier = bundleID(row);
        NSString *key = identifier.length ? [@"b:" stringByAppendingString:identifier.lowercaseString]
                                          : [@"p:" stringByAppendingString:[row[@"pid"] stringValue]];
        NSDictionary *best = targets[key];
        int score = preference(row, front, entries[key]);
        int previous = best ? preference(best, front, entries[key]) : -1;
        if (score > previous || (score == previous && [row[@"id"] compare:best[@"id"]] == NSOrderedAscending))
            targets[key] = row;
    }
    for (NSString *key in entries.allKeys)
        if (!targets[key])
            [self remove:key];
    for (NSString *key in [targets.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *row = targets[key];
        MWDockEntry *entry = entries[key];
        if (!entry) {
            if (available.firstIndex == NSNotFound)
                continue;
            entries[key] = entry = [MWDockEntry new];
            [self start:entry key:key row:row];
        }
        entry.window = row[@"id"];
        entry.owner = row[@"pid"];
    }
}
@end
