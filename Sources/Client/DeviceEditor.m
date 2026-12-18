#import "DeviceEditor.h"
#import "Devices.h"
#import "Discovery.h"
#import "SettingsForm.h"

@interface MWDeviceEditor : NSPanel <NSTextFieldDelegate, NSNetServiceBrowserDelegate, NSNetServiceDelegate>
@property(nonatomic, readonly) NSDictionary *result;
@end

@implementation MWDeviceEditor {
    NSTextField *name, *user, *remote, *source, *summary, *feedback;
    NSButton *advanced, *automatic, *browse;
    NSPopUpButton *nearby;
    NSArray<MWLocalNetwork *> *networks;
    NSArray<MWLocalNetwork *> *(^readNetworks)(void);
    BOOL fixedSource, suggestedName;
    NSNetServiceBrowser *browser;
    NSMutableDictionary<NSString *, NSNetService *> *services;
    NSTimer *timeout;
}

static NSString *trimmed(NSTextField *field) {
    return [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (NSTextField *)input:(NSString *)value placeholder:(NSString *)placeholder {
    NSTextField *field = [NSTextField textFieldWithString:value ?: @""];
    field.frame = NSMakeRect(0, 0, 320, 24);
    field.placeholderString = placeholder;
    field.usesSingleLineMode = YES;
    field.delegate = self;
    return field;
}

- (instancetype)initWithName:(NSString *)currentName
                     current:(MWEndpoint *)current
                    networks:(NSArray<MWLocalNetwork *> *(^)(void))local {
    self = [super initWithContentRect:NSMakeRect(0, 0, MWFormWidth, 400)
                            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    if (!self)
        return nil;
    readNetworks = [local copy];
    networks = readNetworks();
    fixedSource = current != nil;
    self.title = @"MacWeave";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;

    NSView *search = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 32)];
    nearby = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 1, 224, 30) pullsDown:NO];
    nearby.target = self;
    nearby.action = @selector(choose:);
    nearby.accessibilityLabel = @"附近的 SSH 设备";
    nearby.autoenablesItems = NO;
    browse = MWFormButton(@"查找附近", self, @selector(toggleSearch:));
    browse.frame = NSMakeRect(230, 0, 90, 32);
    [search addSubview:nearby];
    [search addSubview:browse];
    [self setCandidates:@[] empty:@"可手动填写下方地址"];

    remote = [self input:current.address placeholder:@"192.0.2.2"];
    user = [self input:current.user placeholder:@"远程 Mac 的账户短名称"];
    name = [self input:currentName placeholder:@"选填，默认使用用户名和地址"];
    NSView *details = MWGroup(nil, @[
        MWFormRow(@"附近设备", @"仅供选择，SSH 主机身份未验证。", search),
        MWFormRow(@"远程 IPv4", nil, remote),
        MWFormRow(@"远程用户名", nil, user),
        MWFormRow(@"设备名称", nil, name)
    ]);

    NSView *link = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 32)];
    summary = [NSTextField labelWithString:@""];
    summary.frame = NSMakeRect(0, 6, 236, 20);
    summary.textColor = NSColor.secondaryLabelColor;
    summary.lineBreakMode = NSLineBreakByTruncatingTail;
    source = [self input:current.source placeholder:@"输入本机 IPv4"];
    source.accessibilityLabel = @"本机 IPv4";
    source.frame = NSMakeRect(0, 4, 158, 24);
    automatic = MWFormButton(@"自动", self, @selector(chooseAutomatic:));
    automatic.frame = NSMakeRect(162, 0, 76, 32);
    automatic.toolTip = @"重新按远程地址匹配本机 IPv4";
    advanced = MWFormButton(@"高级…", self, @selector(toggleAdvanced:));
    advanced.frame = NSMakeRect(242, 0, 78, 32);
    for (NSView *view in @[summary, source, automatic, advanced])
        [link addSubview:view];
    NSView *network = MWGroup(nil, @[MWFormRow(@"本机网络", @"自动匹配时优先雷雳网桥。", link)]);

    NSTextField *intro = MWCaption(@"首次连接前，请通过 SSH 核对主机指纹并完成密钥登录。保存后不会自动连接。", NO,
                                   MWGroupWidth);
    NSView *heading = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, NSHeight(intro.frame) + 32)];
    NSTextField *title = [NSTextField labelWithString:current ? @"编辑远程 Mac" : @"添加远程 Mac"];
    title.font = [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold];
    title.frame = NSMakeRect(0, NSHeight(intro.frame) + 5, MWGroupWidth, 27);
    [heading addSubview:title];
    [heading addSubview:intro];
    NSView *actions = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MWGroupWidth, 34)];
    feedback = [NSTextField wrappingLabelWithString:@""];
    feedback.frame = NSMakeRect(0, 0, MWGroupWidth - 200, 34);
    feedback.textColor = NSColor.systemRedColor;
    feedback.font = [NSFont systemFontOfSize:12];
    [actions addSubview:feedback];
    NSButton *cancel = MWFormButton(@"取消", self, @selector(cancelOperation:));
    cancel.frame = NSMakeRect(MWGroupWidth - 190, 0, 90, 34);
    cancel.keyEquivalent = @"\e";
    NSButton *save = MWFormButton(@"保存", self, @selector(save:));
    save.frame = NSMakeRect(MWGroupWidth - 94, 0, 94, 34);
    save.keyEquivalent = @"\r";
    [actions addSubview:cancel];
    [actions addSubview:save];

    NSView *form = MWForm(@[heading, details, network, actions]);
    [self setContentSize:form.frame.size];
    self.contentView = form;
    self.initialFirstResponder = current ? name : remote;
    [self showAdvanced:NO];
    [self updateSource];
    return self;
}

- (void)showAdvanced:(BOOL)show {
    if (!show && source.currentEditor)
        [self makeFirstResponder:nil];
    summary.hidden = show;
    source.hidden = automatic.hidden = !show;
    advanced.title = show ? @"收起" : @"高级…";
}

- (void)toggleAdvanced:(id)sender {
    [self showAdvanced:source.hidden];
}

- (void)updateSource {
    feedback.stringValue = @"";
    MWLocalNetwork *selected = nil;
    if (fixedSource) {
        for (MWLocalNetwork *network in networks)
            if ([network.source isEqual:trimmed(source)])
                selected = network;
    } else {
        selected = MWPreferredNetwork(trimmed(remote), networks);
        source.stringValue = selected.source ?: @"";
        if (!selected && MWValidIPv4(trimmed(remote)))
            [self showAdvanced:YES];
    }
    automatic.enabled = fixedSource || MWValidIPv4(trimmed(remote));
    summary.stringValue = fixedSource ?
        [@"已固定 · " stringByAppendingString:selected.label ?: @"未找到本机接口"] :
        [@"自动 · " stringByAppendingString:selected.label ?: @"按远程地址匹配"];
}

- (void)chooseAutomatic:(id)sender {
    [self makeFirstResponder:nil];
    networks = readNetworks();
    fixedSource = NO;
    [self updateSource];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    feedback.stringValue = @"";
    if (notification.object == source)
        fixedSource = YES;
    if (notification.object == name)
        suggestedName = NO;
    if (notification.object == remote) {
        [nearby selectItemAtIndex:0];
        if (suggestedName)
            name.stringValue = @"";
        suggestedName = NO;
    }
    if (notification.object == remote || notification.object == source)
        [self updateSource];
}

- (NSDictionary *)reject:(NSString *)message field:(NSTextField *)field {
    feedback.stringValue = message;
    if (field == source)
        [self showAdvanced:YES];
    [field selectText:nil];
    return nil;
}

- (NSDictionary *)draft {
    NSString *address = trimmed(remote), *local = trimmed(source), *account = trimmed(user);
    if (!MWValidIPv4(address))
        return [self reject:@"请填写远程 Mac 的 IPv4 地址。" field:remote];
    for (MWLocalNetwork *network in networks)
        if ([address isEqual:network.source])
            return [self reject:@"这是本机地址，请填写远程 Mac 的 IPv4。" field:remote];
    if (!MWValidIPv4(local) || [local isEqual:address])
        return [self reject:fixedSource ? @"请填写与远程地址不同的本机 IPv4。"
                                       : @"未匹配到直连网络，请手动填写本机 IPv4。" field:source];
    MWEndpoint *endpoint = [[MWEndpoint alloc] initWithUser:account source:local address:address];
    if (!endpoint)
        return [self reject:@"请填写有效的 SSH 用户名，例如 studio。" field:user];
    NSString *title = trimmed(name);
    if (!title.length) {
        NSString *fallback = [NSString stringWithFormat:@"%@@%@", account, address];
        title = MWDeviceName(fallback) ?: address;
    }
    if (!MWDeviceName(title))
        return [self reject:@"设备名称限 64 个字符，不能包含换行或控制字符。" field:name];
    return @{@"name" : title, @"endpoint" : endpoint};
}

- (void)save:(id)sender {
    [self makeFirstResponder:nil];
    _result = [self draft];
    if (_result)
        [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)cancelOperation:(id)sender {
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

// Only an explicit search starts Bonjour. Results never change a text field until chosen.
- (void)setCandidates:(NSArray<MWNearbyDevice *> *)peers empty:(NSString *)empty {
    [nearby removeAllItems];
    [nearby addItemWithTitle:peers.count ? [NSString stringWithFormat:@"选择候选设备（%lu）", peers.count] : empty];
    nearby.lastItem.enabled = NO;
    for (MWNearbyDevice *peer in peers) {
        [nearby addItemWithTitle:[NSString stringWithFormat:@"%@  ·  %@  ·  %@", peer.address, peer.network.label,
                                                            peer.name]];
        nearby.lastItem.representedObject = peer;
    }
    [nearby selectItemAtIndex:0];
    nearby.enabled = peers.count > 0;
}

- (void)refreshCandidates {
    NSMutableDictionary *resolved = [NSMutableDictionary dictionary];
    for (NSString *key in services) {
        NSNetService *service = services[key];
        if (service.port == 22 && service.addresses.count)
            resolved[key] = service.addresses;
    }
    [self setCandidates:[MWNearbyDevice candidates:resolved networks:networks] empty:@"正在查找附近设备…"];
}

- (void)choose:(id)sender {
    MWNearbyDevice *peer = nearby.selectedItem.representedObject;
    if (!peer)
        return;
    [self makeFirstResponder:nil];
    [self stopSearch];
    remote.stringValue = peer.address;
    if (suggestedName || !trimmed(name).length) {
        name.stringValue = peer.name;
        suggestedName = YES;
    }
    [self updateSource];
    if (!user.stringValue.length)
        [self makeFirstResponder:user];
}

- (void)stopSearch {
    [timeout invalidate];
    timeout = nil;
    browser.delegate = nil;
    [browser stop];
    browser = nil;
    for (NSNetService *service in services.allValues) {
        service.delegate = nil;
        [service stop];
    }
    services = nil;
    browse.title = @"查找附近";
    if (!nearby.enabled)
        [self setCandidates:@[] empty:@"未找到设备，可手动填写"];
}

- (void)toggleSearch:(id)sender {
    if (browser) {
        [self stopSearch];
        return;
    }
    networks = readNetworks();
    [self updateSource];
    [self setCandidates:@[] empty:@"正在查找附近设备…"];
    browse.title = @"停止查找";
    services = [NSMutableDictionary dictionary];
    browser = [NSNetServiceBrowser new];
    browser.delegate = self;
    [browser scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSModalPanelRunLoopMode];
    __weak MWDeviceEditor *editor = self;
    timeout = [NSTimer timerWithTimeInterval:15 repeats:NO block:^(NSTimer *timer) { [editor stopSearch]; }];
    [NSRunLoop.mainRunLoop addTimer:timeout forMode:NSModalPanelRunLoopMode];
    [browser searchForServicesOfType:@"_ssh._tcp." inDomain:@"local."];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)sender didNotSearch:(NSDictionary *)error {
    if (sender != browser)
        return;
    [self stopSearch];
    [self setCandidates:@[] empty:@"查找失败，请检查本地网络权限"];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)sender didFindService:(NSNetService *)service moreComing:(BOOL)more {
    if (sender != browser || services[service.name] || services.count >= 64)
        return;
    services[service.name] = service;
    service.delegate = self;
    [service scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSModalPanelRunLoopMode];
    [service resolveWithTimeout:5];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)sender
         didRemoveService:(NSNetService *)service
               moreComing:(BOOL)more {
    if (sender != browser)
        return;
    NSNetService *prior = services[service.name];
    prior.delegate = nil;
    [prior stop];
    [services removeObjectForKey:service.name];
    [self refreshCandidates];
}

- (void)netServiceDidResolveAddress:(NSNetService *)service {
    if (services[service.name] == service)
        [self refreshCandidates];
}
@end

NSDictionary *MWEditDevice(NSWindow *parent, NSString *currentName, MWEndpoint *current) {
    if (NSApp.modalWindow || parent.attachedSheet)
        return nil;
    MWDeviceEditor *editor = [[MWDeviceEditor alloc] initWithName:currentName current:current networks:^NSArray *{
        return MWLocalNetwork.current;
    }];
    if (parent.visible)
        [parent beginSheet:editor completionHandler:nil];
    else
        [editor center];
    NSModalResponse response = [NSApp runModalForWindow:editor];
    [editor stopSearch];
    if (editor.sheetParent)
        [parent endSheet:editor returnCode:response];
    else
        [editor close];
    return response == NSModalResponseOK ? editor.result : nil;
}
