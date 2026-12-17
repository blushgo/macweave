#import "../Sources/Display/StartPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    assert(MWMayCreateDesktop(0, 0, 0, false, false, false));
    assert(MWMayCreateDesktop(1, 0x756e6b6e, 0x76697274, false, false, false));
    assert(MWMayCreateDesktop(1, 0x5456, 1, false, false, true));
    assert(!MWMayCreateDesktop(1, 0x5456, 1, false, false, false));
    assert(!MWMayCreateDesktop(2, 0x5456, 1, false, false, true));
    assert(!MWMayCreateDesktop(1, 0x5456, 1, false, true, true));
    assert(!MWMayCreateDesktop(1, 0x5456, 1, true, false, true));
    assert(!MWMayCreateDesktop(1, 0x7212, 0x42, false, false, true));
    assert(!MWMayCreateDesktop(1, 0x610, 1, false, false, true));
    assert(!MWMayCreateDesktop(1, 0, 0, false, false, false));
    puts("OK: headless fallback, migration, duplicate, mirror and monitor guards.");
    return 0;
}
