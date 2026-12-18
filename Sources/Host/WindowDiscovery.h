#pragma once
#import "Access.h"

// Only consider actual AX windows and their direct popup children. Traversing
// arbitrary descendants visits the document contents, which we never need.
static void collectAXWindows(pid_t pid, BOOL hidden, id app, NSDictionary<NSNumber *, SCWindow *> *surfaces,
                             NSMutableOrderedSet *ids, NSMutableDictionary *refs, NSMutableDictionary *parents,
                             NSMutableDictionary *kinds) {
    NSMutableArray *pending = [NSMutableArray arrayWithArray:av(app, @"AXWindows") ?: @[]];
    for (NSString *attr in @[ @"AXFocusedWindow", @"AXMainWindow" ]) {
        id w = av(app, attr);
        if (w && ![pending containsObject:w])
            [pending addObject:w];
    }
    NSMutableSet *visited = [NSMutableSet set];
    for (NSUInteger index = 0; index < pending.count; index++) {
        id w = pending[index];
        NSNumber *key = @(wid(w));
        SCWindow *surface = surfaces[key];
        if (!key.unsignedIntValue || !axOwned(w, pid) || [visited containsObject:key] ||
            (surface && surface.owningApplication.processID != pid))
            continue;
        NSString *role = av(w, @"AXRole"), *subrole = av(w, @"AXSubrole");
        NSString *kind = MWTransientKind(role, subrole);
        if (!kind && !([role isEqual:@"AXWindow"] &&
                       ([subrole isEqual:@"AXStandardWindow"] || [subrole isEqual:@"AXFloatingWindow"])))
            continue;
        [visited addObject:key];
        // AX sheets without their own WindowServer surface are already
        // composited into their parent. They cannot be controlled separately.
        if (!surface && kind)
            continue;
        if (kind) {
            kinds[key] = kind;
            id parent = av(w, @"AXParent");
            unsigned owner = axOwned(parent, pid) ? wid(parent) : 0;
            if (owner && owner != key.unsignedIntValue && surfaces[@(owner)].owningApplication.processID == pid)
                parents[key] = @(owner);
        }
        refs[key] = w;
        if (!surface && ([av(w, @"AXMinimized") boolValue] || hidden))
            [ids addObject:key];
        if (hidden)
            continue;
        NSMutableArray *children = [NSMutableArray arrayWithArray:av(w, @"AXSheets") ?: @[]];
        [children addObjectsFromArray:av(w, @"AXChildren") ?: @[]];
        for (id child in children) {
            NSString *role = av(child, @"AXRole");
            if (!([role isEqual:@"AXWindow"] || [role isEqual:@"AXSheet"] || [role isEqual:@"AXPopover"]) ||
                !axOwned(child, pid) || !MWTransientKind(role, av(child, @"AXSubrole")))
                continue;
            NSNumber *childID = @(wid(child));
            if (!surface || [childID isEqual:key] || surfaces[childID].owningApplication.processID != pid)
                continue;
            // Direct membership in AXSheets/AXChildren is explicit evidence.
            // Do not attach unverified panels by their on-screen location.
            parents[childID] = key;
            if (![visited containsObject:childID])
                [pending addObject:child];
        }
    }
}
