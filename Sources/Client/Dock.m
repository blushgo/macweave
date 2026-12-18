#import "Dock.h"
#import "DockPipe.h"

BOOL MWDockEnabled(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"HideRemoteAppsInDock"];
}
void MWSetDockEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"HideRemoteAppsInDock"];
}

@interface MWDockEntry : NSObject
@property(strong) NSTask *task;
@property(strong) NSNumber *window, *owner;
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
    NSString *name = row[@"app"];
    if (![name isKindOfClass:NSString.class] || !name.length || name.length > 80 ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        name = @"远程应用";
    NSMutableData *info = [[NSJSONSerialization dataWithJSONObject:@{@"app" : name, @"bundle" : bundleID(row)}
                                                           options:0 error:nil] mutableCopy];
    if (!info || info.length >= 2048)
        return;
    [info appendBytes:"\n" length:1];
    NSUInteger slot = available.firstIndex;
    NSString *path = [NSString stringWithFormat:@"MWDock%lu.app/Contents/MacOS/MacWeaveDock", slot];
    NSTask *task = [NSTask new];
    task.executableURL = [directory URLByAppendingPathComponent:path];
    NSPipe *control = [NSPipe pipe], *events = [NSPipe pipe];
    task.standardInput = control;
    task.standardOutput = events;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak MWDock *weakSelf = self;
    __weak MWDockEntry *weakEntry = entry;
    task.terminationHandler = ^(NSTask *ended) {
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
    if (![task launchAndReturnError:nil])
        return;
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
    if (![control.fileHandleForWriting writeData:info error:nil])
        [control.fileHandleForWriting closeAndReturnError:nil];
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
