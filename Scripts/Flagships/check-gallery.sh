#!/bin/bash
# Run after a Debug build-for-testing from this checkout.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${1:-"$PWD/.build/DerivedData/Build/Products/Debug"}
bin="$products/MacPoly.app/Contents/MacOS"
scratch="$PWD/.build/gallery-check"
mkdir -p "$scratch/modules" "$scratch/home" "$scratch/recovery"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1
export CFFIXED_USER_HOME="$scratch/home" MACPOLY_RECOVERY_DIR="$scratch/recovery"
xcrun swiftc -j 2 -parse-as-library -swift-version 5 -module-cache-path "$scratch/modules" \
    -I "$products" -I Sources/PolyGeometry/include -L "$products" \
    -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" \
    Scripts/Flagships/GalleryCheck.swift -o "$scratch/check"
"$scratch/check"
