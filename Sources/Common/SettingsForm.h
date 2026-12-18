#pragma once
#import <AppKit/AppKit.h>

// Shared native form geometry for the viewer and the host. Every group sizes
// to its labels so a long description can wrap without covering a control.
enum { MWFormWidth = 584, MWGroupWidth = MWFormWidth - 44 };
static inline NSTextField *MWCaption(NSString *text, BOOL secondary, CGFloat width) {
    NSTextField *field = [NSTextField wrappingLabelWithString:text];
    field.font = [NSFont systemFontOfSize:secondary ? 11.5 : 13];
    field.textColor = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    field.preferredMaxLayoutWidth = width;
    NSSize fit = [field.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)];
    field.frame = NSMakeRect(0, 0, width, ceil(fit.height) + 1);
    return field;
}
static inline NSButton *MWFormButton(NSString *label, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:label target:target action:action];
    [button sizeToFit];
    return button;
}
static inline NSSwitch *MWFormSwitch(BOOL on, id target, SEL action) {
    NSSwitch *control = [NSSwitch new];
    control.target = target;
    control.action = action;
    control.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    [control sizeToFit];
    return control;
}
static inline NSView *MWFormRow(NSString *title, NSString *help, NSView *control) {
    NSSize size = control.frame.size;
    CGFloat width = MWGroupWidth - 30 - size.width - 16;
    NSTextField *name = MWCaption(title, NO, width);
    NSTextField *detail = help.length ? MWCaption(help, YES, width) : nil;
    CGFloat labels = NSHeight(name.frame) + (detail ? 2 + NSHeight(detail.frame) : 0);
    CGFloat height = MAX(help.length ? 54 : 42, MAX(labels + 16, size.height + 8));
    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, height)];
    [name setFrameOrigin:NSMakePoint(15, floor((height + labels) / 2) - NSHeight(name.frame))];
    [row addSubview:name];
    if (detail) {
        [detail setFrameOrigin:NSMakePoint(15, floor((height - labels) / 2))];
        [row addSubview:detail];
        control.accessibilityHelp = help;
    }
    [control setFrameOrigin:NSMakePoint(MWGroupWidth - size.width - 15, floor((height - size.height) / 2))];
    if (![control isKindOfClass:NSButton.class])
        control.accessibilityLabel = title;
    [row addSubview:control];
    return row;
}
static inline NSView *MWGroup(NSString *title, NSArray<NSView *> *rows) {
    CGFloat height = 0;
    for (NSView *row in rows)
        height += NSHeight(row.frame);
    NSView *group = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, height + (title ? 26 : 0))];
    if (title) {
        NSTextField *heading = [NSTextField labelWithString:title];
        heading.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        heading.frame = NSMakeRect(2, height + 5, MWGroupWidth - 4, 20);
        [group addSubview:heading];
    }
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, height)];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.contentViewMargins = NSZeroSize;
    box.cornerRadius = 11;
    box.borderWidth = .5;
    box.borderColor = NSColor.separatorColor;
    box.fillColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSString *match = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        BOOL dark = [match isEqual:NSAppearanceNameDarkAqua];
        return [NSColor colorWithWhite:dark ? 1 : 0 alpha:dark ? .065 : .035];
    }];
    [group addSubview:box];
    CGFloat y = height;
    for (NSView *row in rows) {
        if (y < height) {
            NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(15, y - 2, MWGroupWidth - 30, 5)];
            line.boxType = NSBoxSeparator;
            [box.contentView addSubview:line];
        }
        y -= NSHeight(row.frame);
        [row setFrameOrigin:NSMakePoint(0, y)];
        [box.contentView addSubview:row];
    }
    return group;
}
static inline NSView *MWForm(NSArray<NSView *> *groups) {
    CGFloat height = 22;
    for (NSView *group in groups)
        height += NSHeight(group.frame) + 18;
    NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWFormWidth, height)];
    CGFloat y = height;
    for (NSView *group in groups) {
        y -= NSHeight(group.frame) + 18;
        [group setFrameOrigin:NSMakePoint(22, y)];
        [form addSubview:group];
    }
    return form;
}
