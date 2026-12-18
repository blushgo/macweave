#import "ConnectionPanel.h"
#import "SettingsForm.h"

@implementation MWConnectionPanel {
    NSTextField *device, *address, *badge, *sharing, *video, *latency, *hint;
    NSButton *primary, *secondary;
}

static NSTextField *caption(NSView *parent, NSRect frame, CGFloat size, NSFontWeight weight, BOOL muted) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = muted ? NSColor.secondaryLabelColor : NSColor.labelColor;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [parent addSubview:label];
    return label;
}
static NSView *metric(NSString *name, NSString *icon, NSTextField **field) {
    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 44)];
    NSImageView *glyph = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:icon
                                                                      accessibilityDescription:nil]];
    glyph.frame = NSMakeRect(13, 11, 22, 21);
    glyph.contentTintColor = NSColor.secondaryLabelColor;
    [row addSubview:glyph];
    caption(row, NSMakeRect(42, 11, 104, 20), 13, NSFontWeightRegular, NO).stringValue = name;
    NSTextField *value = caption(row, NSMakeRect(157, 11, MWGroupWidth - 174, 20), 13, NSFontWeightRegular, YES);
    value.alignment = NSTextAlignmentRight;
    value.accessibilityLabel = name;
    *field = value;
    return row;
}
- (instancetype)initWithTarget:(id)target {
    self = [super initWithContentRect:NSMakeRect(0, 0, MWFormWidth, 360)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                              backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    self.title = @"MacWeave";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;

    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 72)];
    NSImageView *symbol = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"macmini"
                                                                      accessibilityDescription:@"远程 Mac"]];
    symbol.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:38 weight:NSFontWeightMedium];
    symbol.contentTintColor = NSColor.controlAccentColor;
    symbol.frame = NSMakeRect(0, 6, 64, 60);
    [row addSubview:symbol];
    device = caption(row, NSMakeRect(77, 34, 313, 33), 23, NSFontWeightSemibold, NO);
    address = caption(row, NSMakeRect(78, 9, 320, 22), 13, NSFontWeightRegular, YES);
    badge = caption(row, NSMakeRect(398, 24, 140, 23), 13, NSFontWeightMedium, NO);
    badge.alignment = NSTextAlignmentRight;
    NSClickGestureRecognizer *open = [[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                               action:@selector(openDevice:)];
    open.numberOfClicksRequired = 2;
    [row addGestureRecognizer:open];

    NSTextField *scope, *picture, *time;
    NSView *metrics = MWGroup(nil, @[metric(@"共享模式", @"rectangle.on.rectangle", &scope),
                                     metric(@"最近送显", @"play.rectangle", &picture),
                                     metric(@"SSH 往返", @"waveform.path.ecg", &time)]);
    sharing = scope;
    video = picture;
    latency = time;
    latency.toolTip = @"通过连接心跳估算，包含两端调度和排队时间，不代表画面或输入延迟。";
    video.toolTip = @"最近一次实时视频采样。后台预览和静止画面不会持续送帧。";
    hint = MWCaption(@"", YES, MWGroupWidth);
    hint.frame = NSMakeRect(0, 0, MWGroupWidth, 36);
    hint.maximumNumberOfLines = 2;
    NSView *actions = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 32)];
    NSButton *settings = MWFormButton(@"设置…", target, @selector(showSettings:));
    settings.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    settings.imagePosition = NSImageLeading;
    secondary = MWFormButton(@"断开连接", target, @selector(stop:));
    primary = MWFormButton(@"连接远程 Mac", target, @selector(connect:));
    settings.frame = NSMakeRect(0, 0, 96, 32);
    secondary.frame = NSMakeRect(MWGroupWidth - 255, 0, 109, 32);
    primary.frame = NSMakeRect(MWGroupWidth - 134, 0, 134, 32);
    primary.keyEquivalent = @"\r";
    for (NSButton *button in @[settings, secondary, primary])
        [actions addSubview:button];
    NSView *form = MWForm(@[row, metrics, hint, actions]);
    [self setContentSize:form.frame.size];
    self.contentView = form;
    [self center];
    return self;
}
- (void)openDevice:(id)sender {
    if (primary.enabled)
        [primary performClick:nil];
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
    device.stringValue = endpoint.user.capitalizedString ?: @"添加远程 Mac";
    address.stringValue = endpoint ? [NSString stringWithFormat:@"%@@%@", endpoint.user, endpoint.address]
                                   : @"使用已配对的 SSH 账号";
    badge.stringValue = setup ? @"○  待设置" : offline ? @"○  未连接" : locked ? @"●  已锁屏" :
                         busy ? (mode == MWRetrying ? @"◌  等待重连" : @"◌  连接中") : @"●  已连接";
    NSColor *tint = offline ? NSColor.secondaryLabelColor : locked ? NSColor.systemOrangeColor :
                    busy ? NSColor.controlAccentColor : NSColor.systemGreenColor;
    NSMutableAttributedString *label = badge.attributedStringValue.mutableCopy;
    [label addAttribute:NSForegroundColorAttributeName value:tint range:NSMakeRange(0, 1)];
    badge.attributedStringValue = label;
    badge.toolTip = state;
    sharing.stringValue = scope;
    video.stringValue = picture ?: @"—";
    latency.stringValue = time ?: @"—";
    hint.stringValue = message;
    hint.toolTip = message;
    primary.enabled = YES;
    primary.action = @selector(connect:);
    switch (mode) {
        case MWNeedsEndpoint: primary.title = @"设置连接…"; break;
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
    secondary.hidden = setup;
    secondary.title = offline ? @"编辑连接…" : mode == MWRetrying ? @"取消重试" :
                      mode == MWConnecting ? @"取消连接" : @"断开连接";
    secondary.action = offline ? @selector(settings:) : @selector(stop:);
}

- (MWEndpoint *)editEndpoint:(MWEndpoint *)current {
    NSAlert *editor = [NSAlert new];
    editor.messageText = @"设置 MacWeave 连接";
    editor.informativeText = @"使用已配对的 SSH 账号。保存后将连接到这台 Mac。";
    [editor addButtonWithTitle:@"保存并连接"];
    [editor addButtonWithTitle:@"取消"];
    NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 124)];
    NSArray *names = @[ @"远程用户名", @"本机 IPv4", @"远程 IPv4" ];
    NSArray *values = @[ current.user ?: @"", current.source ?: @"", current.address ?: @"" ];
    NSArray *examples = @[ @"remoteuser", @"192.0.2.1", @"192.0.2.2" ];
    NSMutableArray<NSTextField *> *fields = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSTextField *label = [NSTextField labelWithString:names[i]];
        label.frame = NSMakeRect(1, 98 - 33 * i, 93, 22);
        [form addSubview:label];
        NSTextField *field = [NSTextField textFieldWithString:values[i]];
        field.frame = NSMakeRect(98, 98 - 33 * i, 219, 24);
        field.placeholderString = examples[i];
        field.accessibilityLabel = names[i];
        [form addSubview:field];
        [fields addObject:field];
    }
    NSTextField *warning = [NSTextField labelWithString:@""];
    warning.frame = NSMakeRect(1, 0, 318, 24);
    warning.textColor = NSColor.systemRedColor;
    [form addSubview:warning];
    editor.accessoryView = form;
    editor.window.initialFirstResponder = fields[0];
    while (editor.runModal == NSAlertFirstButtonReturn) {
        for (NSTextField *field in fields)
            field.stringValue =
                [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        MWEndpoint *endpoint = [[MWEndpoint alloc] initWithUser:fields[0].stringValue
                                                         source:fields[1].stringValue
                                                        address:fields[2].stringValue];
        if (!endpoint) {
            warning.stringValue = @"请填写有效的用户名和两个不同的 IPv4 地址。";
            continue;
        }
        if ([endpoint writeToURL:MWEndpoint.settingsURL error:nil])
            return endpoint;
        warning.stringValue = @"无法保存设置，请检查本机目录权限。";
    }
    return nil;
}
@end
