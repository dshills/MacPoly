#!/bin/bash
# Run after a Debug build-for-testing from this checkout.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${1:-"$PWD/.build/DerivedData/Build/Products/Debug"}
bin="$products/MacPoly.app/Contents/MacOS"
scratch="$PWD/.build/gallery-check"
mkdir -p "$scratch/modules" "$scratch/recovery"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1
CFFIXED_USER_HOME=$(mktemp -d "$scratch/home.XXXXXXXX")
export CFFIXED_USER_HOME MACPOLY_RECOVERY_DIR="$scratch/recovery"
if [[ -n "${MACPOLY_CHECK_STUDY:-}" ]]; then
    # The isolated home otherwise hides the optional gallery from the test app.
    sourceGallery="$HOME/Library/Application Support/MacPoly/Gallery"
    testSupport="$CFFIXED_USER_HOME/Library/Application Support/MacPoly"
    [[ -d "$sourceGallery" ]] || { echo "No local gallery at $sourceGallery" >&2; exit 1; }
    mkdir -p "$testSupport"
    ln -s "$sourceGallery" "$testSupport/Gallery"
    trap 'unlink "$testSupport/Gallery"' EXIT
fi
xcrun swiftc -j 2 -parse-as-library -swift-version 5 -module-cache-path "$scratch/modules" \
    -I "$products" -I Sources/PolyGeometry/include -L "$products" \
    -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" \
    Scripts/Flagships/GalleryCheck.swift -o "$scratch/check"
"$scratch/check"
