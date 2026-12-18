#pragma once
#include <stdbool.h>
#include <stdint.h>

// Only stage next to the known virtual desktop during a live handoff. A real
// monitor, mirrored pair, another instance or unknown setup stays untouched.
static inline bool MWMayCreateDesktop(uint32_t count, uint32_t vendor, uint32_t model, bool builtIn, bool mirrored,
                                      bool existing5K) {
    if (!count)
        return true;
    if (count != 1 || builtIn || mirrored)
        return false;
    bool fallback = vendor == 0x756e6b6e && model == 0x76697274; // WindowServer 'unkn' / 'virt'
    bool migrating = vendor == 0x5456 && model == 1 && existing5K; // TailRemote virtual display
    return fallback || migrating;
}
