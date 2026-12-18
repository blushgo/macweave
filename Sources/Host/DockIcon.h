#pragma once
#import "Access.h"
#import "DockPipe.h"

// Resolve the application from the host's existing shareable window record.
// Never accept a path, bundle identifier or file lookup supplied by the viewer.
static inline NSData *MWDockPixels(NSImage *icon) {
    NSRect rect = NSMakeRect(0, 0, MWDockSide, MWDockSide);
    CGImageRef image = [icon CGImageForProposedRect:&rect context:nil hints:nil];
    if (!image)
        return nil;
    NSMutableData *data = [NSMutableData dataWithLength:MWDockBytes];
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, MWDockSide, MWDockSide, 8, MWDockSide * 4,
                                                rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!context)
        return nil;
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawImage(context, CGRectMake(0, 0, MWDockSide, MWDockSide), image);
    CGContextRelease(context);
    return data;
}

static inline NSDictionary *MWDockIconReply(NSDictionary *row, NSDictionary *request) {
    NSString *token = request[@"token"];
    if (![row[@"pid"] isEqual:request[@"pid"]] || ![row[@"id"] isEqual:request[@"id"]] ||
        (![row[@"ax"] boolValue] && ![row[@"otherSpace"] boolValue]) || ![token isKindOfClass:NSString.class] ||
        token.length != 36 || ![[NSUUID alloc] initWithUUIDString:token] || isLocked())
        return nil;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:[row[@"pid"] intValue]];
    if (!eligible(app) || app.terminated || ![(app.bundleIdentifier ?: @"") isEqual:row[@"bundle"]])
        return nil;
    static NSData *placeholder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        placeholder = MWDockPixels([NSWorkspace.sharedWorkspace iconForFileType:@"app"]);
    });
    NSData *pixels = MWDockPixels(app.icon);
    if ((!pixels || [pixels isEqual:placeholder]) && app.bundleURL.fileURL)
        pixels = MWDockPixels([NSWorkspace.sharedWorkspace iconForFile:app.bundleURL.path]);
    if (!pixels || [pixels isEqual:placeholder] || isLocked())
        return nil;
    return @{@"event" : @"dockIcon", @"token" : token, @"rgba" : [pixels base64EncodedStringWithOptions:0]};
}
