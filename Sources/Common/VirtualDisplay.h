#pragma once
#import <Cocoa/Cocoa.h>

// Slot zero belongs to the optional desktop process. Positive slots are
// short-lived full-screen displays owned by a single host session.
enum { MWDisplayVendor = 0x7212, MWDisplayProduct = 0x42, MWDisplaySerial = 0x605100 };

@protocol MWDescriptor
@property(strong) dispatch_queue_t queue;
@property(copy) NSString *name;
@property unsigned maxPixelsHigh, maxPixelsWide, serialNum, productID, vendorID;
@property CGSize sizeInMillimeters;
@property(copy) void (^terminationHandler)(id, id);
@end
@protocol MWModes
@property(copy) NSArray *modes;
@property unsigned hiDPI;
@end
@protocol MWMode
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(CGFloat)rate;
@end
@protocol MWExtra
@property(readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)settings;
@end

static BOOL MWIs5KMode(CGDisplayModeRef m) {
    return m && CGDisplayModeGetWidth(m) == 2560 && CGDisplayModeGetHeight(m) == 1440 &&
           CGDisplayModeGetPixelWidth(m) == 5120 && CGDisplayModeGetPixelHeight(m) == 2880 &&
           fabs(CGDisplayModeGetRefreshRate(m) - 60) < .5;
}

static id<MWExtra> MWMakeDisplay(int slot) {
    Class desc = NSClassFromString(@"CGVirtualDisplayDescriptor"),
          mode = NSClassFromString(@"CGVirtualDisplayMode"),
          settings = NSClassFromString(@"CGVirtualDisplaySettings"),
          display = NSClassFromString(@"CGVirtualDisplay");
    if (!desc || !mode || !settings || !display)
        return nil;
    @try {
        id<MWDescriptor> d = [desc new];
        d.queue = dispatch_queue_create("macweave.screen", DISPATCH_QUEUE_SERIAL);
        d.name = slot == 0 ? @"MacWeave Display" : [NSString stringWithFormat:@"MacWeave %d", slot];
        d.maxPixelsWide = 5120;
        d.maxPixelsHigh = 2880;
        d.vendorID = MWDisplayVendor;
        d.productID = MWDisplayProduct;
        d.serialNum = MWDisplaySerial + slot;
        d.sizeInMillimeters = CGSizeMake(600, 337.5);
        d.terminationHandler = ^(id a, id b) {
        };
        id<MWExtra> v = [(id<MWExtra>)[display alloc] initWithDescriptor:d];
        if (!v)
            return nil;
        id<MWModes> cfg = [settings new];
        cfg.hiDPI = 1;
        cfg.modes = @[
            [(id<MWMode>)[mode alloc] initWithWidth:5120 height:2880 refreshRate:60],
            [(id<MWMode>)[mode alloc] initWithWidth:2560 height:1440 refreshRate:60]
        ];
        return [v applySettings:cfg] ? v : nil;
    } @catch (NSException *exception) {
        return nil;
    }
}
