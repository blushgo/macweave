#pragma once
#import "VideoProfile.h"

// Missing keys keep the existing behaviour. These preferences never grant
// sharing privileges and contain no enrollment or authentication material.
static NSString *const MWManualLaunch = @"ConnectManually";
static NSString *const MWManualDesktop = @"OpenDesktopManually";
static NSString *const MWDesktopWindowed = @"DesktopStartsWindowed";
static NSString *const MWKeepLanguage = @"KeepRemoteLanguage";
static NSString *const MWKeepShortcuts = @"KeepCommandShortcutsLocal";
static NSString *const MWReverseScroll = @"ReverseRemoteScroll";
static NSString *const MWVideoPreference = @"LiveVideoProfile";
static inline BOOL MWPreference(NSString *key) {
    return [NSUserDefaults.standardUserDefaults boolForKey:key];
}
static inline void MWSetPreference(NSString *key, BOOL on) {
    [NSUserDefaults.standardUserDefaults setBool:on forKey:key];
}
static inline void MWSetPreferredVideo(NSDictionary *value) {
    if (MWValidVideoProfile(value))
        [NSUserDefaults.standardUserDefaults setObject:value forKey:MWVideoPreference];
}
static inline NSDictionary *MWPreferredVideo(void) {
    id p = [NSUserDefaults.standardUserDefaults dictionaryForKey:MWVideoPreference];
    return MWValidVideoProfile(p) ? p : MWDefaultVideoProfile();
}
