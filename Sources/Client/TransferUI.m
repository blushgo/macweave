#import "TransferUI.h"
#import "TransferPasteboard.h"
#import "Windows.h"

// A new viewer session starts with both toggles off. Only a user action can
// create a ticket. All network and sheet callbacks must match that ticket.
@interface MWTransferUI : NSObject
@property(weak) Link *link;
@property NSUInteger available, enabled;
@property(copy) NSString *token;
- (void)menu:(NSMenu *)menu;
- (void)stop;
- (BOOL)sendFile:(NSURL *)url inWindow:(NSWindow *)window;
- (void)receive:(NSDictionary *)event;
@end

static MWTransferUI *current;
void MWTransferStart(Link *link, id capabilities) {
    MWTransferStop();
    current = [MWTransferUI new];
    current.link = link;
    if (MWUnsigned(capabilities, MWTransferText | MWTransferFiles))
        current.available = [capabilities unsignedIntegerValue];
}
void MWTransferStop(void) {
    [current stop];
    current = nil;
}
BOOL MWTransferBusy(void) { return current.token != nil; }
NSUInteger MWTransferAvailable(void) {
    return current.token ? 0 : current.available;
}
NSUInteger MWTransferEnabled(void) {
    return current.enabled;
}
void MWToggleTransfer(NSUInteger kind) {
    if ((kind == MWTransferText || kind == MWTransferFiles) && (MWTransferAvailable() & kind) && !isLocked()) {
        current.enabled ^= kind;
        updateMenus();
    }
}
void MWTransferMenu(NSMenu *menu) {
    [current menu:menu];
}
void MWTransferReceive(NSDictionary *event) {
    [current receive:event];
}
BOOL MWTransferAcceptsDrop(void) {
    return (current.enabled & MWTransferFiles) && !current.token && !isLocked();
}
BOOL MWTransferDrop(NSWindow *window, NSURL *url) {
    return MWTransferAcceptsDrop() && [current sendFile:url inWindow:window];
}

@implementation MWTransferUI {
    __weak NSWindow *_parent;
    __weak NSWindow *_sheet;
    NSString *_expected, *_name;
    NSData *_upload;
    NSUInteger _offset, _size;
    NSInteger _clipboardChange;
    int _destination;
}
- (instancetype)init {
    if ((self = [super init]))
        _destination = -1;
    return self;
}
- (void)post:(NSString *)action fields:(NSDictionary *)fields expecting:(NSString *)reply {
    if (!_token || current != self || isLocked())
        return;
    _expected = reply;
    NSMutableDictionary *d = [@{@"op" : @"transfer", @"token" : _token, @"action" : action} mutableCopy];
    if (fields)
        [d addEntriesFromDictionary:fields];
    [_link post:d];
}
- (void)finish:(NSString *)notice {
    _token = nil;
    _expected = nil;
    _upload = nil;
    _name = nil;
    _offset = _size = 0;
    if (_destination >= 0) {
        close(_destination);
        _destination = -1;
    }
    if (_sheet.sheetParent)
        [_parent endSheet:_sheet returnCode:NSModalResponseCancel];
    _sheet = nil;
    updateMenus();
    if (notice && _parent.visible && !_parent.attachedSheet && !isLocked()) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = notice;
        [alert addButtonWithTitle:@"好"];
        _sheet = alert.window;
        [alert beginSheetModalForWindow:_parent completionHandler:nil];
    }
}
- (void)stop {
    _enabled = 0;
    [self finish:nil];
}
- (void)cancel:(id)sender {
    [self post:@"cancel" fields:nil expecting:nil];
    [self finish:nil];
}
- (BOOL)valid:(NSString *)ticket {
    return current == self && _link && [_token isEqual:ticket] && _parent.visible && !isLocked();
}
- (BOOL)begin:(NSUInteger)kind window:(NSWindow *)window {
    if (current != self || !(_enabled & kind) || _token || !window.visible || window.attachedSheet || isLocked())
        return NO;
    _parent = window;
    _token = NSUUID.UUID.UUIDString;
    NSString *ticket = _token;
    __weak MWTransferUI *weak = self;
    later(MWTransferLifetime, ^{
        if ([weak.token isEqual:ticket])
            [weak cancel:nil];
    });
    updateMenus();
    return YES;
}
- (void)confirm:(NSString *)title detail:(NSString *)detail action:(NSString *)action then:(dispatch_block_t)go {
    NSString *ticket = _token;
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = detail;
    [alert addButtonWithTitle:@"取消"];
    [alert addButtonWithTitle:action];
    _sheet = alert.window;
    [alert beginSheetModalForWindow:_parent completionHandler:^(NSModalResponse result) {
        if (![self valid:ticket])
            return;
        self->_sheet = nil;
        if (result == NSAlertSecondButtonReturn)
            go();
        else
            [self cancel:nil];
    }];
}
- (void)toggle:(NSMenuItem *)item {
    if (current == self)
        MWToggleTransfer(item.tag);
}
- (void)text:(NSMenuItem *)item {
    if (![self begin:MWTransferText window:NSApp.keyWindow])
        return;
    BOOL send = item.tag == 1;
    [self confirm:send ? @"将本机剪贴板传到远程 Mac？" : @"将远程剪贴板传到本机？"
           detail:send ? @"读取本机当前的纯文本，替换远程剪贴板。最多 16 KiB。"
                       : @"读取远程当前的纯文本，替换本机剪贴板。最多 16 KiB。"
           action:send ? @"发送" : @"接收"
             then:^{
                 if (send) {
                     NSData *bytes = MWTextBytes(MWReadClipboard());
                     if (!bytes) {
                         [self finish:@"没有可传送的纯文本，或内容超过 16 KiB"];
                         return;
                     }
                     [self post:@"putText" fields:@{@"data" : [bytes base64EncodedStringWithOptions:0]} expecting:@"ok"];
                 } else {
                     self->_clipboardChange = NSPasteboard.generalPasteboard.changeCount;
                     [self post:@"getText" fields:nil expecting:@"text"];
                 }
             }];
}
- (void)prepareFile:(NSURL *)url {
    NSString *name = url.lastPathComponent;
    int dir = MWLocalURL(url) ? MWOpenDirectory(url.URLByDeletingLastPathComponent) : -1;
    struct stat info;
    BOOL valid = MWFileInfo(dir, name, &info);
    if (dir >= 0)
        close(dir);
    if (!valid) {
        [self finish:@"请选择单个普通文件，大小为 1 字节至 1 MiB，且路径不含符号链接"];
        return;
    }
    NSString *detail = [NSString stringWithFormat:@"%@（%lld 字节）\n保存到远程 ~/MacWeave/Inbox，不覆盖同名文件。",
                                                  name, info.st_size];
    [self confirm:@"将这个文件传到远程 Mac？" detail:detail action:@"发送" then:^{
        int fd = MWOpenDirectory(url.URLByDeletingLastPathComponent);
        if (fd >= 0) {
            self->_upload = MWReadFile(fd, name, info);
            close(fd);
        }
        if (!self->_upload) {
            [self finish:@"文件已变化或无法读取"];
            return;
        }
        [self post:@"begin" fields:@{@"name" : name, @"size" : @(info.st_size)} expecting:@"next"];
    }];
}
- (BOOL)sendFile:(NSURL *)url inWindow:(NSWindow *)window {
    if (![self begin:MWTransferFiles window:window])
        return NO;
    [self prepareFile:url];
    return YES;
}
- (void)choose:(BOOL)destination {
    NSString *ticket = _token;
    NSOpenPanel *panel = NSOpenPanel.openPanel;
    panel.canChooseDirectories = destination;
    panel.canChooseFiles = !destination;
    panel.allowsMultipleSelection = NO;
    panel.resolvesAliases = NO;
    panel.prompt = destination ? @"接收文件" : @"选择文件";
    panel.message = destination ? [NSString stringWithFormat:@"接收 %@（%lu 字节）到所选目录，不覆盖同名文件。",
                                                             _name, (unsigned long)_size]
                                : @"选择单个 1 MiB 以内的普通文件";
    _sheet = panel;
    [panel beginSheetModalForWindow:_parent completionHandler:^(NSModalResponse result) {
        if (![self valid:ticket])
            return;
        self->_sheet = nil;
        if (result != NSModalResponseOK) {
            [self cancel:nil];
        } else if (!destination) {
            [self prepareFile:panel.URL];
        } else if ((self->_destination = MWOpenDirectory(panel.URL)) < 0) {
            [self post:@"cancel" fields:nil expecting:nil];
            [self finish:@"无法打开所选目录，请避免符号链接"];
        } else {
            [self post:@"getFile" fields:nil expecting:@"file"];
        }
    }];
}
- (void)files:(NSMenuItem *)item {
    if (![self begin:MWTransferFiles window:NSApp.keyWindow])
        return;
    if (item.tag == 1)
        [self choose:NO];
    else
        [self post:@"offer" fields:nil expecting:@"offer"];
}
- (void)receive:(NSDictionary *)event {
    if (!_expected || ![self valid:event[@"token"]])
        return;
    if (![_expected isEqual:event[@"action"]]) {
        [self finish:[_expected isEqual:@"offer"] ? @"请在远端 ~/MacWeave/Outbox 放置一个 1 MiB 以内的普通文件"
                                                 : @"传送失败，请检查权限、内容是否有效或文件是否重名"];
        return;
    }
    NSString *action = _expected;
    _expected = nil;
    if ([action isEqual:@"ok"]) {
        [self finish:_upload ? @"已保存到远程 ~/MacWeave/Inbox" : @"已发送到远程剪贴板"];
    } else if ([action isEqual:@"text"]) {
        NSString *text = MWDecodeText(event[@"data"]);
        BOOL ok = text && _clipboardChange == NSPasteboard.generalPasteboard.changeCount && MWWriteClipboard(text);
        [self finish:ok ? @"已接收到本机剪贴板" : @"本机剪贴板已变化，或没有可接收的纯文本"];
    } else if ([action isEqual:@"offer"] && MWTransferName(event[@"name"]) &&
               MWUnsigned(event[@"size"], MWFileLimit) && [event[@"size"] unsignedIntegerValue]) {
        _name = event[@"name"];
        _size = [event[@"size"] unsignedIntegerValue];
        [self choose:YES];
    } else if ([action isEqual:@"file"]) {
        NSData *bytes = MWDecode(event[@"data"], _size);
        BOOL ok = bytes.length == _size && MWCreateFile(_destination, _name, bytes);
        [self finish:ok ? @"文件已接收" : @"文件未保存，请检查目录权限或同名文件"];
    } else if ([action isEqual:@"next"] && _offset < _upload.length && MWUnsigned(event[@"offset"], MWFileLimit) &&
               [event[@"offset"] unsignedIntegerValue] == _offset) {
        NSRange part = NSMakeRange(_offset, MIN(MWPartSize, _upload.length - _offset));
        NSData *bytes = [_upload subdataWithRange:part];
        _offset += part.length;
        [self post:@"part" fields:@{@"offset" : @(part.location), @"data" : [bytes base64EncodedStringWithOptions:0]}
         expecting:_offset < _upload.length ? @"next" : @"ok"];
    } else {
        [self cancel:nil];
    }
}
- (void)menu:(NSMenu *)menu {
    for (NSUInteger kind = MWTransferText; kind <= MWTransferFiles; kind <<= 1) {
        BOOL text = kind == MWTransferText;
        if (!text)
            [menu addItem:NSMenuItem.separatorItem];
        NSString *title = text ? @"本次连接允许传送纯文本" : @"本次连接允许传送文件";
        if (!(_available & kind))
            title = [title stringByAppendingString:@"（需在 Host 设置开启后重连）"];
        NSMenuItem *toggle = [menu addItemWithTitle:title action:@selector(toggle:) keyEquivalent:@""];
        toggle.tag = kind;
        toggle.target = self;
        toggle.state = _enabled & kind ? NSControlStateValueOn : NSControlStateValueOff;
        toggle.enabled = !_token && (_available & kind);
        NSArray *titles = text ? @[@"发送本机剪贴板…", @"接收远程剪贴板…"]
                               : @[@"发送文件到远程收件箱…", @"从远程发件箱接收文件…"];
        NSInteger tag = 0;
        for (NSString *name in titles) {
            NSMenuItem *item = [menu addItemWithTitle:name action:text ? @selector(text:) : @selector(files:)
                                        keyEquivalent:@""];
            item.target = self;
            item.tag = ++tag;
            item.enabled = !_token && (_enabled & kind);
        }
    }
    if (_token) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:@"取消传送" action:@selector(cancel:) keyEquivalent:@""].target = self;
    }
}
@end
