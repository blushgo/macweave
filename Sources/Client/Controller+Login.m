// Remote lock screen: read-only preview, the interactive login window and automatic unlock enrollment.
#import "Controller.h"
#import "Library.h"
#import "SettingsWindow.h"
#import "UnlockPanel.h"


@implementation Controller (Login)
- (BOOL)previewInFront {
    return self.isSelected && !shuttingDown && remoteLocked && canPreviewLogin && linkSession &&
           NSApp.active && status.keyWindow && status.visible && !status.miniaturized &&
           (status.occlusionState & NSWindowOcclusionStateVisible) && !isLocked();
}
- (void)endLoginPreview {
    [loginPreview stop];
    loginPreview = nil;
}
- (BOOL)presentLogin {
    if (!self.isSelected || !remoteLocked || !canViewLogin || !linkSession || shuttingDown || isLocked())
        return NO;
    [self endLoginPreview];
    if (!loginWindow) {
        loginWindow = [[MWLoginWindow alloc] initWithLink:linkSession target:self];
        if (!loginWindow)
            return NO;
        if (device)
            [(NSWindow *)(id)loginWindow setTitle:[self.displayName stringByAppendingString:@" · 远程 Mac 锁屏"]];
        loginWindow.delegate = self;
    }
    [loginWindow makeKeyAndOrderFront:nil];
    [status orderOut:nil];
    return YES;
}
- (void)awaitUnlock:(NSDictionary *)packet initial:(BOOL)initial {
    remoteLocked = YES;
    canViewLogin = [packet[@"loginView"] isEqual:@YES] && [packet[@"loginVideo"] isEqual:@YES];
    canPreviewLogin = canViewLogin && [packet[@"loginPreview"] isEqual:@YES];
    waiting = YES;
    tries = 0;
    state = @"远程 Mac 已锁屏";
    [linkSession pauseInput];
    [self stopViewing];
    if (!self.isSelected)
        return;
    // Do not wake the remote display or take focus behind another application.
    [preferences orderOut:nil];
    // Keep a focused list in place unless an explicit connection qualifies
    // for the original one-shot unlock in the interactive viewer.
    BOOL offer = initial && NSApp.active && canViewLogin && unlockAccountMatches &&
                 [autoUnlock matches:linkSession.unlockBinding];
    if (NSApp.active && (offer || !canPreviewLogin || !status.keyWindow) && [self presentLogin]) {
        if (offer)
            [loginWindow prepareAutoUnlock:autoUnlock];
        return;
    }
    [self displayStatus];
    if (NSApp.active)
        [status makeKeyAndOrderFront:nil];
    else
        [status orderFront:nil];
}
- (void)retireLogin {
    [self endLoginPreview];
    loginWindow.delegate = nil;
    [loginWindow close];
    loginWindow = nil;
}
- (void)editUnlock:(id)sender {
    if (!self.isSelected || !endpoint || isLocked())
        return;
    Link *original = linkSession;
    MWEditAutoUnlock(autoUnlock, endpoint, ^NSString *{
        return original == linkSession && unlockAccountMatches && (connected || remoteLocked)
            ? original.unlockBinding : nil;
    });
    updateMenus();
}
- (void)viewLogin:(id)sender {
    [self presentLogin];
}
@end
