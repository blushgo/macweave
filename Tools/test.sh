#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
for script in build build-dock install display-login; do bash -n "Tools/$script.sh"; done

flags=(-fobjc-arc -mmacosx-version-min=15.0 -Wall -Werror -Wno-unused-function
       -Wno-deprecated-declarations -ISources/Common -ISources/Client -ISources/Host)
xcrun clang "${flags[@]}" -framework Foundation -framework CoreGraphics Tests/DesktopTests.m -o build/DesktopTests
build/DesktopTests
libs=(-framework AppKit -framework Foundation -framework QuartzCore -framework CoreGraphics)
xcrun clang "${flags[@]}" "${libs[@]}" -framework AVFoundation Tests/SharingTests.m -o build/SharingTests
build/SharingTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/SessionTests.m -o build/SessionTests
build/SessionTests
xcrun clang "${flags[@]}" "${libs[@]}" -framework ApplicationServices -framework AVFoundation -framework CoreMedia -framework CoreVideo \
  Tests/SettingsTests.m Sources/Client/SettingsWindow.m Sources/Client/ConnectionPanel.m \
  Sources/Client/Endpoint.m -o build/SettingsTests
if [[ "${MW_TEST_APPKIT:-0}" == 1 ]]; then build/SettingsTests; fi
xcrun clang "${flags[@]}" "${libs[@]}" -framework Carbon -framework ApplicationServices \
  Tests/LockedChannelTests.m Sources/Host/TransferServer.m -o build/LockedChannelTests
for scenario in default private legacy still locked live desktop stop exitLock; do build/LockedChannelTests "$scenario"; done
echo "OK: lock screen opt-in, desktop-only transport, permission loss and queue retirement."
xcrun clang "${flags[@]}" "${libs[@]}" -framework Carbon -framework ApplicationServices \
  -framework ScreenCaptureKit Tests/LoginDisplayTests.m -o build/LoginDisplayTests
build/LoginDisplayTests
xcrun clang "${flags[@]}" "${libs[@]}" -framework Carbon -framework ApplicationServices -framework ScreenCaptureKit \
  Tests/SecurePointerTests.m -o build/SecurePointerTests
build/SecurePointerTests
registry=(Sources/Client/Devices.m Sources/Client/Endpoint.m Sources/Client/AutoUnlock.m)
xcrun clang "${flags[@]}" "${libs[@]}" -framework Security Tests/DeviceTests.m "${registry[@]}" -o build/DeviceTests
build/DeviceTests
xcrun clang "${flags[@]}" "${libs[@]}" -framework SystemConfiguration -framework Security -framework ApplicationServices \
  Tests/DiscoveryTests.m Sources/Client/Discovery.m Sources/Client/DeviceEditor.m "${registry[@]}" -o build/DiscoveryTests
build/DiscoveryTests
# ClientPresentationTests includes the controller and application delegate itself.
client=()
for file in Sources/Client/*.m; do
  case "$file" in
    Sources/Client/main.m|Sources/Client/Library.m|Sources/Client/Controller*.m) ;;
    *) client+=("$file") ;;
  esac
done
xcrun clang "${flags[@]}" "${libs[@]}" -framework Carbon -framework ApplicationServices -framework AVFoundation \
  -framework CoreMedia -framework CoreVideo -framework ImageIO -framework VideoToolbox -framework Security \
  -framework SystemConfiguration Tests/ClientPresentationTests.m "${client[@]}" -o build/ClientPresentationTests
build/ClientPresentationTests
if [[ "${MW_TEST_APPKIT:-0}" == 1 ]]; then
  build/ClientPresentationTests -TestDesktopAppKit YES -DesktopStartsWindowed NO -OpenDesktopManually NO
  build/ClientPresentationTests -TestDesktopAppKit YES -DesktopStartsWindowed YES -OpenDesktopManually YES
fi
xcrun clang "${flags[@]}" "${libs[@]}" -framework Security Tests/AutoUnlockTests.m Sources/Client/AutoUnlock.m \
  -o build/AutoUnlockTests
build/AutoUnlockTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/WireTests.m -o build/WireTests
build/WireTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/CompositionTests.m -o build/CompositionTests
build/CompositionTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/WindowRelationsTests.m -o build/WindowRelationsTests
build/WindowRelationsTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/ConnectionTests.m Sources/Client/Endpoint.m \
  Sources/Host/Bridge.m -o build/ConnectionTests
build/ConnectionTests
xcrun clang "${flags[@]}" Tests/DisplayTests.m -o build/DisplayTests
build/DisplayTests
xcrun clang "${flags[@]}" -framework Foundation Tests/TransferTests.m Sources/Host/TransferServer.m \
  -o build/TransferTests
build/TransferTests
xcrun clang "${flags[@]}" -framework Foundation Tests/DockTests.m Sources/Client/Dock.m -o build/DockTests
for slot in 1 2; do
  path="build/DockFixtures/MWDock$slot.app/Contents/MacOS"
  mkdir -p "$path"
  cp build/DockTests "$path/MacWeaveDock"
done
build/DockTests
for target in Host Client Display Dock; do
  xcrun clang "${flags[@]}" -fsyntax-only Sources/"$target"/*.m
done
echo "OK: all targets passed compiler checks."
