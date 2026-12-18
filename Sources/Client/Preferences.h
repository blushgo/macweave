#pragma once
#import "VideoProfile.h"

// Missing keys keep the existing behaviour. These preferences never grant
// sharing privileges and contain no enrollment or authentication material.
static NSString *const MWDisableWindowSync = @"DisableWindowSync";
static NSString *const MWHideRemoteApps = @"HideRemoteAppsInDock";
static NSString *const MWLockWhenClosing = @"LockOnExplicitDisconnect";
static NSString *const MWManualLaunch = @"ConnectManually";
static NSString *const MWManualDesktop = @"OpenDesktopManually";
static NSString *const MWDesktopWindowed = @"DesktopStartsWindowed";
static NSString *const MWKeepLanguage = @"KeepRemoteLanguage";
static NSString *const MWKeepShortcuts = @"KeepCommandShortcutsLocal";
static NSString *const MWReverseScroll = @"ReverseRemoteScroll";
static NSString *const MWVideoPreference = @"LiveVideoProfile";
