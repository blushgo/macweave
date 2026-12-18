#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-all}" in
  host|client|display|all) ;;
  *) echo "Usage: bash Tools/build.sh [host|client|display|all]" >&2; exit 2 ;;
esac

version=0.3.0
minimum_os=15.0
flags=(-fobjc-arc -O2 -Wall -Wno-unused-function -Wno-deprecated-declarations
       "-mmacosx-version-min=$minimum_os" -ISources/Common)
libs=(-framework Foundation -framework AppKit -framework ApplicationServices -framework Carbon
      -framework QuartzCore -framework CoreMedia -framework CoreVideo -framework VideoToolbox
      -framework ScreenCaptureKit -framework AVFoundation -framework ImageIO -framework IOKit)

mkdir -p build/MacWeave.iconset
xcrun clang "${flags[@]}" Tools/Icon.m -framework AppKit -framework CoreGraphics -o build/Icon
build/Icon build/MacWeave.iconset
iconutil -c icns build/MacWeave.iconset

bundle() {
  local role="$1" name="$2" binary="$3" identifier="$4" hidden="$5"
  local app="build/$name.app"
  local contents="$app/Contents" network=""
  mkdir -p "$contents/MacOS" "$contents/Resources"
  cp build/MacWeave.icns "$contents/Resources/"
  if [[ "$role" == Client ]]; then
    bash Tools/build-dock.sh "$contents"
    network="<key>NSBonjourServices</key><array><string>_ssh._tcp</string></array><key>NSLocalNetworkUsageDescription</key><string>查找附近的 Mac，通过已配对的 SSH 连接显示和控制远程窗口。</string>"
  fi
  cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>io.github.blushgo.macweave.$identifier</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>MacWeave</string>
<key>CFBundleExecutable</key><string>$binary</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>$minimum_os</string>
<key>LSUIElement</key><$hidden/>
<key>NSHighResolutionCapable</key><true/>$network
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 blushgo. MIT License.</string>
</dict></plist>
PLIST
  plutil -lint "$contents/Info.plist"
  local frameworks=("${libs[@]}")
  if [[ "$role" == Client ]]; then
    frameworks+=(-framework Security -framework SystemConfiguration)
  fi
  if [[ "$role" == Display ]]; then
    frameworks=(-framework AppKit -framework CoreGraphics)
  fi
  xcrun clang "${flags[@]}" Sources/"$role"/*.m "${frameworks[@]}" -o "$contents/MacOS/$binary"
  codesign --force --sign "${MACWEAVE_SIGN_IDENTITY:--}" --timestamp=none "$app"
  codesign --verify --strict --deep "$app"
  echo "Built $app"
}

target="${1:-all}"
if [[ "$target" == host || "$target" == all ]]; then
  bundle Host "MacWeave Host" MacWeaveHost host true
fi
if [[ "$target" == client || "$target" == all ]]; then
  bundle Client MacWeave MacWeave client false
fi
if [[ "$target" == display || "$target" == all ]]; then
  bundle Display "MacWeave Display" MacWeaveDisplay display true
fi
