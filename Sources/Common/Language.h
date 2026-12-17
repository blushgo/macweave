#pragma once
#import <Carbon/Carbon.h>
static NSString *languageName(TISInputSourceRef i) {
    if (!i)
        return @"-";
    NSString *s = (__bridge NSString *)TISGetInputSourceProperty(i, kTISPropertyInputSourceID);
    return [s isEqual:@"com.apple.keylayout.ABC"]            ? @"A"
           : [s isEqual:@"com.apple.inputmethod.SCIM.ITABC"] ? @"P"
                                                             : @"-";
}
static NSString *language(void) {
    TISInputSourceRef i = TISCopyCurrentKeyboardInputSource();
    NSString *s = languageName(i);
    if (i)
        CFRelease(i);
    return s;
}
static BOOL selectLang(NSString *s) {
    if (!([s isEqual:@"A"] || [s isEqual:@"P"]))
        return NO;
    if ([language() isEqual:s])
        return YES;
    NSArray *ls = CFBridgingRelease(TISCreateInputSourceList(NULL, false));
    for (id z in ls)
        if ([languageName((__bridge TISInputSourceRef)z) isEqual:s])
            return TISSelectInputSource((__bridge TISInputSourceRef)z) == noErr;
    return NO;
}
