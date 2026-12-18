#import "Library.h"

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        library = [MWLibrary new];
        NSApp.delegate = library;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
        return 0;
    }
}
