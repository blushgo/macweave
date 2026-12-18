#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
bash -n Tools/display-login.sh

flags=(-fobjc-arc -mmacosx-version-min=15.0 -Wall -Werror -Wno-unused-function
       -Wno-deprecated-declarations -ISources/Common -ISources/Client -ISources/Host)
xcrun clang "${flags[@]}" -framework Foundation -framework CoreGraphics Tests/DesktopTests.m -o build/DesktopTests
build/DesktopTests
libs=(-framework AppKit -framework Foundation -framework QuartzCore -framework CoreGraphics)
xcrun clang "${flags[@]}" "${libs[@]}" Tests/SessionTests.m -o build/SessionTests
build/SessionTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/WireTests.m -o build/WireTests
build/WireTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/CompositionTests.m -o build/CompositionTests
build/CompositionTests
xcrun clang "${flags[@]}" "${libs[@]}" Tests/ConnectionTests.m Sources/Client/Endpoint.m \
  Sources/Host/Bridge.m -o build/ConnectionTests
build/ConnectionTests
xcrun clang "${flags[@]}" Tests/DisplayTests.m -o build/DisplayTests
build/DisplayTests
for target in Host Client Display; do
  xcrun clang "${flags[@]}" -fsyntax-only Sources/"$target"/*.m
done
echo "OK: all targets passed compiler checks."
