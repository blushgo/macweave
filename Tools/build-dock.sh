#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
contents="${1:?Missing client Contents directory}"
slots="$(awk '/^#define MW_DOCK_SLOTS / { print $3 }' Sources/Common/DockPipe.h)"
mkdir -p build
xcrun clang -fobjc-arc -mmacosx-version-min=15.0 -O2 -Wall -ISources/Common \
    Sources/Dock/main.m -framework Foundation -framework AppKit -o build/MacWeaveDock

# Each slot is signed once. The viewer can rename a copy without changing its contents.
for ((i=1; i<=slots; i++)); do
  helper="$contents/Helpers/MWDock$i.app"
  mkdir -p "$helper/Contents/MacOS"
  cp build/MacWeaveDock "$helper/Contents/MacOS/MacWeaveDock"
  cat > "$helper/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MacWeave · $i</string>
<key>CFBundleIdentifier</key><string>io.github.blushgo.macweave.dock.$i</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>MacWeaveDock</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
  codesign --force --sign "${MACWEAVE_SIGN_IDENTITY:--}" --timestamp=none "$helper"
  codesign --verify --strict "$helper"
done
