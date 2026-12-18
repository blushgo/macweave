#import "ConnectionPanel.h"
#import "SettingsForm.h"
#import "VideoSurface.h"

enum { SidebarWidth = 232, MinSidebar = 206, MinDetail = 500 };

static NSTextField *caption(NSView *parent, NSRect frame, CGFloat size, NSFontWeight weight, BOOL muted) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = muted ? NSColor.secondaryLabelColor : NSColor.labelColor;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [parent addSubview:label];
    return label;
}
static NSImage *symbol(NSString *name) {
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
}
static NSImageView *glyph(NSView *parent, NSRect frame, NSString *name, CGFloat size) {
    NSImageView *image = [NSImageView imageViewWithImage:symbol(name)];
    image.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightRegular];
    image.contentTintColor = NSColor.secondaryLabelColor;
    image.frame = frame;
    [parent addSubview:image];
    return image;
}
static NSButton *iconButton(NSString *title, NSString *icon, id target, SEL action) {
    NSButton *button = [NSButton buttonWithImage:symbol(icon) target:target action:action];
    button.bordered = NO;
    button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightMedium];
    button.toolTip = button.accessibilityLabel = title;
    return button;
}
static NSView *metric(NSString *name, NSString *icon, NSTextField **field) {
    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 36)];
    glyph(row, NSMakeRect(13, 8, 22, 20), icon, 14);
    caption(row, NSMakeRect(42, 7, 90, 20), 13, NSFontWeightRegular, NO).stringValue = name;
    NSTextField *value = caption(row, NSMakeRect(134, 7, MWGroupWidth - 151, 20), 13, NSFontWeightRegular, YES);
    value.autoresizingMask = NSViewWidthSizable;
    value.alignment = NSTextAlignmentRight;
    value.accessibilityLabel = name;
    *field = value;
    return row;
}

@interface MWDeviceRowView : NSTableRowView
@end
@implementation MWDeviceRowView
- (NSBackgroundStyle)interiorBackgroundStyle {
    return NSBackgroundStyleNormal;
}
- (void)drawSelectionInRect:(NSRect)dirty {
    [[NSColor.controlAccentColor colorWithAlphaComponent:self.emphasized ? .21 : .14] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 10, 1) xRadius:8 yRadius:8] fill];
}
@end

@interface MWConnectionPanel () <NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, NSMenuDelegate>
@end

@implementation MWConnectionPanel {
    __weak id _target;
    NSTableView *table;
    NSArray<NSDictionary *> *devices;
    NSDictionary *selected;
    BOOL updating;
    NSView *details, *empty, *placeholder;
    NSImageView *preview, *art;
    AVSampleBufferDisplayLayer *loginPlayer;
    NSUInteger loginSamples;
    NSWindowSharingType priorSharing;
    NSTextField *device, *address, *badge, *network, *sharing, *video, *latency, *hint, *prompt, *emptyHint;
    NSButton *primary, *secondary, *firstDevice;
    MWHomeMode currentMode;
}

- (instancetype)initWithTarget:(id)target {
    self = [super initWithContentRect:NSMakeRect(0, 0, SidebarWidth + 1 + MWFormWidth, 640)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                      NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                              backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    _target = target;
    self.title = @"MacWeave";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;

    details = [self detailView];
    CGFloat height = NSHeight(details.frame);
    [self setContentSize:NSMakeSize(SidebarWidth + 1 + MWFormWidth, height)];
    self.contentMinSize = NSMakeSize(MinSidebar + 1 + MinDetail, 504);
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:self.contentView.bounds];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    [split addSubview:[self sidebar:height]];
    NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(SidebarWidth + 1, 0, MWFormWidth, height)];
    [right addSubview:details];
    empty = [self emptyView];
    [right addSubview:empty];
    [split addSubview:right];
    split.delegate = self;
    self.contentView = split;
    self.initialFirstResponder = table;
    [self center];
    return self;
}
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)position ofSubviewAt:(NSInteger)index {
    return MinSidebar;
}
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)position ofSubviewAt:(NSInteger)index {
    return MIN(380, NSWidth(split.bounds) - split.dividerThickness - MinDetail);
}
- (void)splitView:(NSSplitView *)split resizeSubviewsWithOldSize:(NSSize)previous {
    CGFloat w = NSWidth(split.bounds), h = NSHeight(split.bounds);
    CGFloat left = MIN(NSWidth(split.subviews[0].frame), w - split.dividerThickness - MinDetail);
    CGFloat x = left + split.dividerThickness;
    split.subviews[0].frame = NSMakeRect(0, 0, left, h);
    split.subviews[1].frame = NSMakeRect(x, 0, w - x, h);
}

- (NSView *)sidebar:(CGFloat)height {
    NSVisualEffectView *side = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, SidebarWidth, height)];
    side.material = NSVisualEffectMaterialSidebar;
    side.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    NSTextField *heading = caption(side, NSMakeRect(18, height - 42, 144, 24), 16, NSFontWeightSemibold, NO);
    heading.stringValue = @"我的设备";
    heading.autoresizingMask = NSViewMinYMargin;
    NSButton *add = iconButton(@"添加设备", @"plus", self, @selector(addDevice:));
    add.frame = NSMakeRect(SidebarWidth - 44, height - 44, 30, 30);
    add.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    [side addSubview:add];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 56, SidebarWidth, height - 110)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    table = [[NSTableView alloc] initWithFrame:scroll.contentView.bounds];
    table.style = NSTableViewStyleInset;
    table.backgroundColor = NSColor.clearColor;
    table.headerView = nil;
    table.rowHeight = 54;
    table.accessibilityLabel = @"设备列表";
    table.allowsEmptySelection = NO;
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"device"];
    column.editable = NO;
    [table addTableColumn:column];
    table.dataSource = self;
    table.delegate = self;
    table.target = self;
    table.doubleAction = @selector(openRow:);
    table.menu = [NSMenu new];
    table.menu.delegate = self;
    scroll.documentView = table;
    [table sizeLastColumnToFit];
    [side addSubview:scroll];

    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(16, 54, SidebarWidth - 32, 1)];
    line.boxType = NSBoxSeparator;
    line.autoresizingMask = NSViewWidthSizable;
    [side addSubview:line];
    NSButton *settings = MWFormButton(@"设置…", _target, @selector(showSettings:));
    settings.image = symbol(@"gearshape");
    settings.imagePosition = NSImageLeading;
    settings.bordered = NO;
    settings.frame = NSMakeRect(10, 12, 78, 30);
    [side addSubview:settings];
    return side;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)sender {
    return devices.count;
}
- (NSTableRowView *)tableView:(NSTableView *)sender rowViewForRow:(NSInteger)index {
    return [MWDeviceRowView new];
}
- (NSView *)tableView:(NSTableView *)sender viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index {
    NSDictionary *row = devices[index];
    CGFloat width = column.width;
    NSView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, width, sender.rowHeight)];
    BOOL favorite = [row[@"favorite"] boolValue], main = [row[@"default"] boolValue];
    NSImageView *icon = glyph(cell, NSMakeRect(3, 12, 30, 30), @"desktopcomputer", 19);
    if ([row[@"status"] isEqual:@"已锁屏"])
        icon.contentTintColor = NSColor.systemOrangeColor;
    else if ([row[@"online"] boolValue])
        icon.contentTintColor = NSColor.systemGreenColor;
    else if ([row[@"busy"] boolValue])
        icon.contentTintColor = NSColor.controlAccentColor;
    NSTextField *name = caption(cell, NSMakeRect(40, 27, width - (favorite ? 64 : 44), 20),
                                13, NSFontWeightMedium, NO);
    name.stringValue = row[@"name"];
    name.autoresizingMask = NSViewWidthSizable;
    NSTextField *state = caption(cell, NSMakeRect(40, 7, width - 44, 18), 11.5, NSFontWeightRegular, YES);
    state.autoresizingMask = NSViewWidthSizable;
    state.stringValue = main ? [row[@"status"] stringByAppendingString:@"  ·  默认"] : row[@"status"];
    if (favorite) {
        NSImageView *star = glyph(cell, NSMakeRect(width - 20, 29, 16, 16), @"star.fill", 11);
        star.autoresizingMask = NSViewMinXMargin;
        star.contentTintColor = NSColor.systemOrangeColor;
        star.accessibilityLabel = @"已收藏";
    }
    cell.toolTip = [NSString stringWithFormat:@"%@\n%@@%@", row[@"name"], row[@"user"], row[@"address"]];
    return cell;
}
- (void)renderDevices:(NSArray<NSDictionary *> *)rows selected:(NSString *)identifier {
    NSUInteger index = [rows indexOfObjectPassingTest:^BOOL(NSDictionary *row, NSUInteger i, BOOL *stop) {
        return [row[@"id"] isEqual:identifier];
    }];
    NSDictionary *choice = index == NSNotFound ? nil : rows[index];
    BOOL changed = ![devices isEqual:rows];
    BOOL switched = selected != choice && ![selected[@"id"] isEqual:choice[@"id"]];
    BOOL aligned = choice ? table.selectedRow == index : table.selectedRow == -1;
    if (!changed && !switched && aligned)
        return;
    selected = choice;
    // The old mode belongs to the previous device. Wait for the controller's
    // detail update before accepting another thumbnail.
    if (switched) {
        [self clearLoginPreview];
        currentMode = MWNeedsEndpoint;
    }
    if (switched || ![selected[@"online"] boolValue])
        [self renderPreview:nil locked:NO];

    // A heartbeat may change a status. Keep the user's scroll position and
    // never treat a programmatic selection after reordering as a new request.
    updating = YES;
    NSArray *old = devices;
    devices = [rows copy];
    if (devices.count != old.count)
        [table reloadData];
    else if (changed) {
        NSIndexSet *dirty = [rows indexesOfObjectsPassingTest:^BOOL(NSDictionary *row, NSUInteger i, BOOL *stop) {
            // The network label includes a running timer, visible only in the detail view.
            for (NSString *key in @[@"id", @"name", @"favorite", @"default", @"status", @"user",
                                    @"address", @"online", @"busy"])
                if (![row[key] isEqual:old[i][key]])
                    return YES;
            return NO;
        }];
        if (dirty.count)
            [table reloadDataForRowIndexes:dirty columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    }
    if (selected && table.selectedRow != index)
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    else if (!selected)
        [table deselectAll:nil];
    if (switched && selected)
        [table scrollRowToVisible:index];
    updating = NO;
}
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSInteger index = table.selectedRow;
    if (!updating && index >= 0 && index < devices.count && _deviceAction) {
        NSString *identifier = devices[index][@"id"];
        if (![selected[@"id"] isEqual:identifier]) {
            [self clearLoginPreview];
            [self renderPreview:nil locked:NO];
            _deviceAction(@"select", identifier);
        }
    }
}
- (void)openRow:(NSTableView *)sender {
    NSInteger index = sender.clickedRow;
    if (index >= 0 && index < devices.count && primary.enabled && _deviceAction &&
        [selected[@"id"] isEqual:devices[index][@"id"]])
        _deviceAction(@"open", devices[index][@"id"]);
}
- (void)addDevice:(id)sender {
    if (_deviceAction)
        _deviceAction(@"add", nil);
}
- (void)editDevice:(id)sender {
    if (_deviceAction && selected)
        _deviceAction(@"edit", selected[@"id"]);
}
- (void)menuAction:(NSMenuItem *)item {
    if (_deviceAction && item.enabled)
        _deviceAction(item.identifier, item.representedObject);
}
- (void)showMenu:(NSButton *)sender {
    [sender.menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, 0) inView:sender];
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    menu.autoenablesItems = NO;
    NSInteger index = menu == table.menu ? table.clickedRow : table.selectedRow;
    if (index < 0 || index >= devices.count)
        return;
    NSDictionary *row = devices[index];
    BOOL available = ![row[@"online"] boolValue] && ![row[@"busy"] boolValue];
    BOOL favorite = [row[@"favorite"] boolValue];
    void (^add)(NSString *, NSString *, NSString *, BOOL) = ^(NSString *action, NSString *title,
                                                                NSString *image, BOOL enabled) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(menuAction:) keyEquivalent:@""];
        item.target = self;
        item.identifier = action;
        item.image = symbol(image);
        item.representedObject = row[@"id"];
        item.enabled = enabled;
    };
    add(@"edit", @"编辑设备…", @"pencil", available);
    add(@"favorite", favorite ? @"取消收藏" : @"添加到收藏", favorite ? @"star.slash" : @"star", YES);
    add(@"default", @"设为默认设备", @"checkmark.circle", ![row[@"default"] boolValue]);
    [menu addItem:NSMenuItem.separatorItem];
    add(@"up", @"上移", @"arrow.up", index > 0 && [devices[index - 1][@"favorite"] boolValue] == favorite);
    add(@"down", @"下移", @"arrow.down",
        index + 1 < devices.count && [devices[index + 1][@"favorite"] boolValue] == favorite);
    [menu addItem:NSMenuItem.separatorItem];
    add(@"remove", @"移除设备…", @"trash", available);
}

- (NSView *)emptyView {
    NSView *group = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 424, 208)];
    [group setFrameOrigin:NSMakePoint((MWFormWidth - 424) / 2, (NSHeight(details.frame) - 208) / 2)];
    group.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
    glyph(group, NSMakeRect(162, 137, 100, 70), @"desktopcomputer", 52).contentTintColor = NSColor.controlAccentColor;
    NSTextField *title = caption(group, NSMakeRect(0, 99, 424, 30), 21, NSFontWeightSemibold, NO);
    title.stringValue = @"添加第一台远程 Mac";
    title.alignment = NSTextAlignmentCenter;
    emptyHint = MWCaption(@"", NO, 424);
    emptyHint.textColor = NSColor.secondaryLabelColor;
    emptyHint.frame = NSMakeRect(0, 52, 424, 42);
    emptyHint.alignment = NSTextAlignmentCenter;
    [group addSubview:emptyHint];
    firstDevice = MWFormButton(@"添加设备…", self, @selector(addDevice:));
    firstDevice.controlSize = NSControlSizeLarge;
    firstDevice.frame = NSMakeRect(143, 0, 138, 38);
    [group addSubview:firstDevice];
    return group;
}
- (NSView *)detailView {
    NSView *header = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 56)];
    header.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    glyph(header, NSMakeRect(0, 3, 55, 50), @"macmini", 34).contentTintColor = NSColor.controlAccentColor;
    device = caption(header, NSMakeRect(66, 23, MWGroupWidth - 220, 33), 23, NSFontWeightSemibold, NO);
    device.accessibilityLabel = @"设备名称";
    address = caption(header, NSMakeRect(67, 1, MWGroupWidth - 220, 21), 13, NSFontWeightRegular, YES);
    address.accessibilityLabel = @"连接地址";
    address.lineBreakMode = NSLineBreakByTruncatingMiddle;
    device.autoresizingMask = address.autoresizingMask = NSViewWidthSizable;
    badge = caption(header, NSMakeRect(MWGroupWidth - 148, 16, 102, 22), 13, NSFontWeightMedium, NO);
    badge.alignment = NSTextAlignmentRight;
    badge.autoresizingMask = NSViewMinXMargin;
    NSButton *more = iconButton(@"更多设备操作", @"ellipsis.circle", self, @selector(showMenu:));
    more.frame = NSMakeRect(MWGroupWidth - 32, 12, 32, 32);
    more.autoresizingMask = NSViewMinXMargin;
    more.menu = [NSMenu new];
    more.menu.delegate = self;
    [header addSubview:more];

    NSBox *screen = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 260)];
    screen.boxType = NSBoxCustom;
    screen.titlePosition = NSNoTitle;
    screen.contentViewMargins = NSZeroSize;
    screen.cornerRadius = 11;
    screen.borderColor = NSColor.separatorColor;
    screen.borderWidth = .5;
    screen.fillColor = NSColor.underPageBackgroundColor;
    screen.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    preview = [[NSImageView alloc] initWithFrame:NSInsetRect(screen.contentView.bounds, 1, 1)];
    preview.imageScaling = NSImageScaleProportionallyUpOrDown;
    preview.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    preview.accessibilityLabel = @"桌面预览";
    preview.wantsLayer = YES;
    preview.layer.cornerRadius = 10;
    preview.layer.masksToBounds = YES;
    [screen.contentView addSubview:preview];
    placeholder = [[NSView alloc] initWithFrame:NSMakeRect((MWGroupWidth - 320) / 2, 89, 320, 82)];
    placeholder.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
    art = glyph(placeholder, NSMakeRect(120, 29, 80, 52), @"display", 38);
    prompt = caption(placeholder, NSMakeRect(0, 0, 320, 21), 13, NSFontWeightRegular, YES);
    prompt.alignment = NSTextAlignmentCenter;
    [screen.contentView addSubview:placeholder];
    for (NSView *view in @[header, screen]) {
        NSClickGestureRecognizer *open = [[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                                   action:@selector(openDevice:)];
        open.numberOfClicksRequired = 2;
        [view addGestureRecognizer:open];
    }

    NSTextField *link, *scope, *picture, *time;
    NSView *metrics = MWGroup(nil, @[metric(@"本机网络", @"network", &link),
                                     metric(@"共享模式", @"rectangle.on.rectangle", &scope),
                                     metric(@"最近送显", @"play.rectangle", &picture),
                                     metric(@"SSH 往返", @"waveform.path.ecg", &time)]);
    network = link;
    sharing = scope;
    video = picture;
    latency = time;
    latency.toolTip = @"通过连接心跳估算，包含两端调度和排队时间，不代表画面或输入延迟。";
    video.toolTip = @"最近一次实时视频采样。后台预览和静止画面不会持续送帧。";
    NSBox *box = metrics.subviews.firstObject;
    metrics.autoresizingMask = box.autoresizingMask = NSViewWidthSizable;
    for (NSView *child in box.contentView.subviews)
        child.autoresizingMask = NSViewWidthSizable;
    hint = MWCaption(@"", YES, MWGroupWidth);
    hint.frame = NSMakeRect(0, 0, MWGroupWidth, 34);
    hint.autoresizingMask = NSViewWidthSizable;
    hint.maximumNumberOfLines = 2;
    NSView *actions = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 38)];
    actions.autoresizingMask = NSViewWidthSizable;
    secondary = MWFormButton(@"断开连接", _target, @selector(stop:));
    primary = MWFormButton(@"连接远程 Mac", _target, @selector(connect:));
    secondary.frame = NSMakeRect(MWGroupWidth - 284, 0, 122, 38);
    primary.frame = NSMakeRect(MWGroupWidth - 150, 0, 150, 38);
    primary.keyEquivalent = @"\r";
    for (NSButton *button in @[secondary, primary]) {
        button.controlSize = NSControlSizeLarge;
        button.autoresizingMask = NSViewMinXMargin;
        [actions addSubview:button];
    }
    NSView *form = MWForm(@[header, screen, metrics, hint, actions]);
    form.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    form.hidden = YES;
    return form;
}
- (void)openDevice:(id)sender {
    if (!details.hidden && primary.enabled)
        [primary performClick:nil];
}
- (BOOL)presentLoginPreview:(CMSampleBufferRef)sample {
    if (!sample || currentMode != MWCanViewLogin || !selected || details.hidden)
        return NO;
    if (!loginPlayer) {
        preview.image = nil;
        priorSharing = self.sharingType;
        self.sharingType = NSWindowSharingNone;
        preview.accessibilityLabel = @"锁屏预览";
        loginPlayer = MWAttachPlayer(preview, YES);
    }
    if (!MWPresentVideo(preview, loginPlayer, sample))
        return NO;
    loginSamples++;
    if (loginPlayer.readyForDisplay) {
        placeholder.hidden = YES;
        CVImageBufferRef image = CMSampleBufferGetImageBuffer(sample);
        preview.accessibilityHelp = [NSString stringWithFormat:@"只读 · HEVC %zu × %zu · %lu 帧",
            CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image), (unsigned long)loginSamples];
    }
    return YES;
}
- (void)clearLoginPreview {
    if (!loginPlayer)
        return;
    [loginPlayer flushAndRemoveImage];
    [loginPlayer removeFromSuperlayer];
    loginPlayer = nil;
    loginSamples = 0;
    preview.accessibilityHelp = nil;
    preview.accessibilityLabel = @"桌面预览";
    self.sharingType = priorSharing;
    placeholder.hidden = NO;
}
- (void)renderPreview:(NSImage *)picture locked:(BOOL)locked {
    locked = locked || currentMode == MWLocked || currentMode == MWCanViewLogin;
    BOOL offline = currentMode == MWDisconnected || currentMode == MWNeedsEndpoint;
    BOOL busy = currentMode == MWConnecting || currentMode == MWRetrying;
    if (locked || offline || busy || ![selected[@"online"] boolValue])
        picture = nil;
    if (preview.image != picture)
        preview.image = picture;
    placeholder.hidden = picture != nil || loginPlayer.readyForDisplay;
    if (picture)
        return;
    NSString *message = currentMode == MWCanViewLogin ? @"双击查看系统锁屏" :
        locked ? @"远程 Mac 已锁屏" : offline ? @"连接后可查看桌面预览" :
        busy ? @"正在等待连接…" : currentMode == MWDesktopClosed ? @"暂无预览，双击打开桌面" :
        currentMode == MWDesktopOpen ? @"暂无预览，双击返回桌面" :
        currentMode == MWDesktopStarting || currentMode == MWDiscovering ? @"正在获取桌面预览…" : @"远程 Mac 未共享桌面";
    if ([prompt.stringValue isEqual:message])
        return;
    art.image = symbol(locked ? @"lock.fill" : busy ? @"arrow.triangle.2.circlepath" : @"display");
    prompt.stringValue = message;
}
- (void)renderDevice:(MWEndpoint *)endpoint
                mode:(MWHomeMode)mode
               state:(NSString *)state
             sharing:(NSString *)scope
               video:(NSString *)picture
             latency:(NSString *)time
                hint:(NSString *)message {
    BOOL setup = mode == MWNeedsEndpoint, offline = setup || mode == MWDisconnected;
    BOOL locked = mode == MWLocked || mode == MWCanViewLogin;
    BOOL busy = mode == MWRetrying || mode == MWConnecting;
    currentMode = mode;
    if (mode != MWCanViewLogin)
        [self clearLoginPreview];
    if (locked || offline || busy || !preview.image)
        [self renderPreview:nil locked:locked];
    details.hidden = setup;
    empty.hidden = !setup;
    firstDevice.keyEquivalent = setup ? @"\r" : @"";
    primary.keyEquivalent = setup ? @"" : @"\r";
    if (setup) {
        emptyHint.stringValue = message;
        return;
    }
    device.stringValue = selected[@"name"] ?: endpoint.user;
    device.toolTip = device.stringValue;
    address.stringValue = [NSString stringWithFormat:@"%@@%@", endpoint.user, endpoint.address];
    address.toolTip = address.stringValue;
    badge.stringValue = offline ? @"○  未连接" : locked ? @"●  已锁屏" :
                         busy ? (mode == MWRetrying ? @"◌  等待重连" : @"◌  连接中") : @"●  已连接";
    NSColor *tint = offline ? NSColor.secondaryLabelColor : locked ? NSColor.systemOrangeColor :
                    busy ? NSColor.controlAccentColor : NSColor.systemGreenColor;
    NSMutableAttributedString *label = badge.attributedStringValue.mutableCopy;
    [label addAttribute:NSForegroundColorAttributeName value:tint range:NSMakeRange(0, 1)];
    badge.attributedStringValue = label;
    badge.toolTip = state;
    network.stringValue = selected[@"network"] ?: @"—";
    network.toolTip = network.stringValue;
    sharing.stringValue = scope;
    video.stringValue = picture ?: @"—";
    latency.stringValue = time ?: @"—";
    hint.stringValue = message;
    hint.toolTip = message;
    primary.enabled = YES;
    primary.action = @selector(connect:);
    switch (mode) {
        case MWNeedsEndpoint: break;
        case MWDisconnected: primary.title = @"连接远程 Mac"; break;
        case MWRetrying: primary.title = @"立即重连"; break;
        case MWConnecting: primary.title = @"正在连接…"; primary.enabled = NO; break;
        case MWLocked: primary.title = @"等待解锁"; primary.enabled = NO; break;
        case MWCanViewLogin: primary.title = @"查看锁屏"; primary.action = @selector(viewLogin:); break;
        case MWDiscovering: primary.title = @"正在获取桌面…"; primary.enabled = NO; break;
        case MWNoDesktop: primary.title = @"开启窗口同步"; primary.action = @selector(toggleWindowSync:); break;
        case MWMirrorsOnly: primary.title = @"显示窗口"; break;
        case MWNoWindows: primary.title = @"暂无窗口"; primary.enabled = NO; break;
        case MWDesktopStarting: primary.title = @"正在打开…"; primary.enabled = NO; break;
        case MWDesktopClosed: primary.title = @"打开桌面"; break;
        case MWDesktopOpen: primary.title = @"返回桌面"; break;
    }
    secondary.title = offline ? @"编辑设备…" : mode == MWRetrying ? @"取消重试" :
                      mode == MWConnecting ? @"取消连接" : @"断开连接";
    secondary.target = offline ? self : _target;
    secondary.action = offline ? @selector(editDevice:) : @selector(stop:);
}
@end
