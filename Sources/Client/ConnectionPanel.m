#import "ConnectionPanel.h"
#import "Dock.h"

@implementation MWConnectionPanel {
    NSTextField *headline, *countLabel, *detail, *hint;
    NSButton *primary, *secondary, *settings;
}

- (NSTextField *)label:(NSRect)frame size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 2;
    [self.contentView addSubview:label];
    return label;
}

- (NSButton *)button:(NSString *)title x:(int)x target:(id)target action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.frame = NSMakeRect(x, 17, 123, 35);
    [self.contentView addSubview:button];
    return button;
}

- (instancetype)initWithTarget:(id)target {
    self = [super initWithContentRect:NSMakeRect(0, 0, 488, 278)
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (!self)
        return nil;
    self.title = @"MacWeave · 融窗";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    self.collectionBehavior =
        NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
    NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    icon.frame = NSMakeRect(15, 182, 78, 78);
    [self.contentView addSubview:icon];
    headline = [self label:NSMakeRect(102, 209, 375, 48)
                      size:18
                    weight:NSFontWeightSemibold
                     color:NSColor.labelColor];
    countLabel = [self label:NSMakeRect(103, 181, 370, 27)
                        size:13
                      weight:NSFontWeightRegular
                       color:NSColor.secondaryLabelColor];
    detail = [self label:NSMakeRect(29, 111, 436, 55) size:15 weight:NSFontWeightMedium color:NSColor.labelColor];
    hint = [self label:NSMakeRect(29, 61, 436, 44)
                  size:13
                weight:NSFontWeightRegular
                 color:NSColor.secondaryLabelColor];
    settings = [self button:@"连接设置…" x:22 target:target action:@selector(settings:)];
    secondary = [self button:@"断开连接" x:215 target:target action:@selector(stop:)];
    primary = [self button:@"连接远程 Mac" x:342 target:target action:@selector(connect:)];
    primary.keyEquivalent = @"\r";
    return self;
}

- (void)renderTitle:(NSString *)title
            summary:(NSString *)summary
             detail:(NSString *)info
               hint:(NSString *)message
          connected:(BOOL)connected
            waiting:(BOOL)waiting
           retrying:(BOOL)retrying
         needsSetup:(BOOL)needsSetup {
    headline.stringValue = title;
    countLabel.stringValue = summary;
    detail.stringValue = info;
    hint.stringValue = message;
    settings.hidden = connected || waiting || needsSetup;
    primary.title = connected ? @"返回窗口" : needsSetup ? @"设置连接…" : @"连接远程 Mac";
    primary.action = @selector(connect:);
    primary.enabled = !waiting;
    secondary.title = (connected || waiting || retrying) ? @"断开连接" : @"退出";
}
- (void)offerDesktopOnly:(BOOL)available {
    primary.title = available ? @"打开桌面" : @"开启窗口同步";
    primary.action = available ? @selector(connect:) : @selector(toggleWindowSync:);
}
- (void)offerLogin {
    primary.title = @"查看锁屏";
    primary.action = @selector(viewLogin:);
    primary.enabled = YES;
}

- (MWEndpoint *)editEndpoint:(MWEndpoint *)current {
    NSAlert *editor = [NSAlert new];
    editor.messageText = @"设置 MacWeave 连接";
    editor.informativeText = @"使用已配对的 SSH 账号。在 MacWeave 菜单中选择是否同步远程应用的独立窗口。";
    [editor addButtonWithTitle:@"保存并连接"];
    [editor addButtonWithTitle:@"取消"];
    NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 157)];
    NSArray *names = @[ @"远程用户名", @"本机 IPv4", @"远程 IPv4" ];
    NSArray *values = @[ current.user ?: @"", current.source ?: @"", current.address ?: @"" ];
    NSArray *examples = @[ @"remoteuser", @"192.0.2.1", @"192.0.2.2" ];
    NSMutableArray<NSTextField *> *fields = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSTextField *label = [NSTextField labelWithString:names[i]];
        label.frame = NSMakeRect(1, 131 - 33 * i, 93, 22);
        [form addSubview:label];
        NSTextField *field = [NSTextField textFieldWithString:values[i]];
        field.frame = NSMakeRect(98, 131 - 33 * i, 219, 24);
        field.placeholderString = examples[i];
        field.accessibilityLabel = names[i];
        [form addSubview:field];
        [fields addObject:field];
    }
    NSButton *dock = [NSButton checkboxWithTitle:@"在程序坞和 ⌘Tab 中显示远程应用" target:nil action:NULL];
    dock.frame = NSMakeRect(1, 31, 318, 24);
    dock.state = MWDockEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    [form addSubview:dock];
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
        if ([endpoint writeToURL:MWEndpoint.settingsURL error:nil]) {
            MWSetDockEnabled(dock.state == NSControlStateValueOn);
            return endpoint;
        }
        warning.stringValue = @"无法保存设置，请检查本机目录权限。";
    }
    return nil;
}
@end
