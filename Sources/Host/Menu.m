#import "Access.h"
#import "Menu.h"
// Round trips use sibling indices plus every title. No menu is invoked by leaf name alone.
static NSArray *menuTree(id parent, int depth, BOOL masked, int *budget) {
    NSMutableArray *items = [NSMutableArray array];
    if (depth > 14)
        return items;
    int slot = -1;
    for (id x in children(parent)) {
        slot++;
        if (--*budget < 0)
            break;
        NSString *s = av(x, @"AXTitle");
        if (![s isKindOfClass:NSString.class])
            s = @"";
        if (!depth && (slot == 0 && ([s isEqual:@"Apple"] || [s isEqual:@"苹果"] || !s.length)))
            continue;
        NSString *role = av(x, @"AXRole");
        BOOL sep = depth > 0 && (!s.length || [role isEqual:@"AXSeparator"]);
        id sub = sep ? nil : submenu(x);
        BOOL maskChildren =
            masked || (([s containsString:@"最近"] || [s containsString:@"Recent"] || [s isEqual:@"服务"] ||
                        [s isEqual:@"Services"] || [s containsString:@"近期"]));
        NSString *mark = av(x, @"AXMenuItemMarkChar");
        NSString *key = av(x, @"AXMenuItemCmdChar");
        NSNumber *mods = av(x, @"AXMenuItemCmdModifiers");
        if (![key isKindOfClass:NSString.class])
            key = @"";
        id enabled = av(x, @"AXEnabled");
        BOOL on = !masked && (!enabled || [enabled boolValue]);
        NSMutableDictionary *row = [@{
            @"n" : @(slot),
            @"title" : masked && !sep ? [NSString stringWithFormat:@"私密项目 %d", slot + 1] : s,
            @"sep" : @(sep),
            @"checked" : @([mark isKindOfClass:NSString.class] && mark.length > 0),
            @"enabled" : @(on),
            @"key" : key,
            @"mods" : mods ?: @0
        } mutableCopy];
        if (sub)
            row[@"items"] = menuTree(sub, depth + 1, maskChildren, budget);
        [items addObject:row];
    }
    return items;
}
NSArray *menuTreeFor(pid_t p) {
    int budget = 3000;
    return menuTree(av(appRef(p), @"AXMenuBar"), 0, NO, &budget);
}
NSString *performMenu(NSDictionary *d, pid_t p, unsigned i) {
    NSArray *labels = d[@"labels"], *path = d[@"path"];
    if (![labels isKindOfClass:NSArray.class] || ![path isKindOfClass:NSArray.class] || path.count < 2 ||
        path.count > 16 || path.count != labels.count)
        return @"invalid";
    id parent = av(appRef(p), @"AXMenuBar"), leaf = nil;
    for (int j = 0; j < path.count; j++) {
        NSArray *items = children(parent);
        NSInteger n = [path[j] integerValue];
        if (n < 0 || n >= items.count)
            return @"missing";
        leaf = items[n];
        NSString *title = av(leaf, @"AXTitle");
        if (!title.length || ![title isEqual:labels[j]] ||
            (!j && ([title isEqual:@"Apple"] || [title isEqual:@"苹果"])))
            return @"changed";
        id enabled = av(leaf, @"AXEnabled");
        if (enabled && ![enabled boolValue])
            return @"disabled";
        if (j + 1 < path.count) {
            parent = submenu(leaf);
            if (!parent)
                return @"missing";
        }
    }
    if (!leaf || submenu(leaf) || !targetFocused(p, i) || !exactWindow(p, i))
        return @"changed";
    AXError code = act(leaf, @"AXPress");
    return code ? @"menuError" : @"performed";
}
static id ctrl(id w, NSString *color) {
    if ([color isEqual:@"red"])
        return av(w, @"AXCloseButton");
    if ([color isEqual:@"yellow"])
        return av(w, @"AXMinimizeButton");
    if ([color isEqual:@"green"])
        return av(w, @"AXFullScreenButton") ?: av(w, @"AXZoomButton");
    return nil;
}
NSDictionary *lights(id w) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    CGRect frame = box(w);
    for (NSString *k in @[ @"red", @"yellow", @"green" ]) {
        id button = ctrl(w, k);
        if (!button)
            continue;
        CGRect b = box(button);
        b.origin.x -= frame.origin.x;
        b.origin.y -= frame.origin.y;
        if (b.size.width >= 6 && b.size.width <= 36 && b.origin.x >= 0 && b.origin.x <= 112 && b.origin.y >= 0 &&
            b.origin.y <= 80)
            r[k] = shape(b);
    }
    return r;
}
