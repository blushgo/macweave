#pragma once
#import "ClientApp.h"
#import "Windows.h"
#import "ConnectionPanel.h"
#import "Devices.h"
#import "Dock.h"
#import "AudioPlayer.h"
#import "AutoUnlock.h"
#import "LoginWindow.h"
#import "LoginPreview.h"
#import "TransferUI.h"
#import "DesktopView.h"

typedef struct { double sent, sample, rtt; } Heartbeat;

@interface Controller : NSObject <NSWindowDelegate, MWWindowSession> {
    @public
    NSMutableDictionary<NSNumber *, Twin *> *twins;
    NSNumber *front, *lastFront;
    NSArray *remoteMenus;
    NSDictionary *video, *desktopFocus;
    BOOL syncWindows, hostSupportsSync, secureInput;
    Link *linkSession;
    double live, lastBeat, lastFrame, nextTry, sampleTime, lastRequest;
    int delivered, tries, extra, latestSeq;
    BOOL waiting, connected, started, paused, applying;
    BOOL remoteLocked;
    BOOL canViewLogin, canPreviewLogin;
    MWLoginPreview *loginPreview;
    MWLoginWindow *loginWindow;
    MWAutoUnlock *autoUnlock;
    BOOL unlockAccountMatches, foregroundConnect;
    NSString *resumeBinding;
    double resumeDeadline;
    NSString *state, *applied, *delivery, *note;
    __weak Twin *armed;
    NSDictionary *hostPermissions;
    BOOL hostSupportsVideo, returnToDesktop;
    MWEndpoint *endpoint;
    unsigned laneEpoch;
    id activity;
    MWDock *dock;
    __weak Twin *pendingDockWindow;
    double dockDeadline;
    BOOL canListen;
    NSString *audioToken;
    MWAudioPlayer *audioPlayer;
    __weak Twin *audioWindow;

    Heartbeat heartbeat;
    double coldUntil, ping, lastHint, connectedAt, lockDeadline, visibilityDeadline;
    uint32_t lastHintID, retiredVideo, retiredPreview;
    BOOL supportsVisibility, sentBackground, supportsLock;
    MWDevice *device;
    MWDesktopView *desktopView;
    MWTransferUI *transfers;
    NSString *visibilityTicket;
}
// Controller.m: connection lifecycle, heartbeat, windows, focus and input.
- (void)setup:(MWDevice *)entry;
- (NSString *)peer;
- (NSUserDefaults *)defaults;
- (NSDictionary *)profile;
- (NSString *)summary;
- (MWHomeMode)homeMode;
- (void)tick;
- (void)displayStatus;
- (void)showStatus;
- (void)start:(BOOL)explicitConnect;
- (void)launchConnection:(BOOL)direct;
- (void)fail:(NSString *)message retry:(BOOL)retry;
- (void)disconnect;
- (void)stopViewing;
- (void)stopAudio;
- (void)transmit:(Twin *)w op:(NSString *)op data:(NSDictionary *)data;
- (void)raiseLocally:(Twin *)w;
- (void)pickWindow:(Twin *)w;
- (Twin *)availableMirror;
- (void)discardMirrors;
- (void)updateDock;
- (void)completeDockSelection;
- (void)pongReceived:(double)t;
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible;
- (void)applicationWillResignActive:(NSNotification *)n;
@end

// Controller+Menus.m: the menu bar, the settings window and their actions.
@interface Controller (Menus)
- (void)menus;
- (void)refreshPreferences;
- (void)connect:(id)sender;
- (void)stop:(id)sender;
- (void)status:(id)sender;
- (void)showSettings:(id)sender;
- (void)toggleWindowSync:(id)sender;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
@end

// Controller+Login.m: remote lock screen preview, login window and unlock enrollment.
@interface Controller (Login)
- (BOOL)previewInFront;
- (void)endLoginPreview;
- (BOOL)presentLogin;
- (void)awaitUnlock:(NSDictionary *)packet initial:(BOOL)initial;
- (void)retireLogin;
- (void)viewLogin:(id)sender;
@end

// Controller+Messages.m: messages, previews and video from the host.
@interface Controller (Messages) <LinkEvents>
- (void)listing:(NSDictionary *)msg;
@end
