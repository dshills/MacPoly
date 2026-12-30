#!/bin/bash
# Test a single unfixed Head II portrait on its own or with a walking body.
set -euo pipefail
cd "$(dirname "$0")/../../.."
products="${1:?absolute path to testable Debug products}"
source="${2:?absolute path to one Head II project}"
run="$(mktemp -d "$PWD/.build/skin-light.XXXXXXXX")"
host="$products/MacPoly.app/Contents/MacOS"
mkdir "$run"/{Temp,Recovery,cache}
export TMPDIR="$run/Temp/" PYTHONDONTWRITEBYTECODE=1
src=Scripts/Iona/HeadStudy
xcrun swiftc -parse-as-library -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$run/cache" -I "$products" -I Sources/PolyGeometry/include -L "$products" \
    -Xlinker -rpath -Xlinker "$host" "$host/MacPoly.debug.dylib" "$src/lightProof.swift" -o "$run/proof"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$run/Recovery"
"$run/proof" "$source" "$run" Native capture
python3 "$src/light-mcp.py" "$products/macpoly" "$source" "$run/hosts" --native "$run/Native.macpoly"
echo "Skin light checks passed in $run"
