#!/bin/bash
# With the focused Debug modules built, generate a fresh comparison under .build.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${MACPOLY_DERIVED_DATA:-$PWD/.build/DD}"
products="$derived/Build/Products/Debug"
test -f "$products/libPolyEvaluation.a" || { echo "Build MacPoly-Focused for testing first." >&2; exit 1; }
mkdir -p .build/anatomy
run=$(mktemp -d "$PWD/.build/anatomy/replay.XXXXXX")
echo "Replay in $run"
export TMPDIR="$run/tmp/" CLANG_MODULE_CACHE_PATH="$run/cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
dev="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
git rev-parse HEAD > "$run/revision"
compile() {
    xcrun swiftc -j 2 -O -swift-version 6 -enable-upcoming-feature ExistentialAny \
        -target "$(uname -m)-apple-macos15.0" -module-cache-path "$run/cache" \
        -I "$products" -I Sources/PolyGeometry/include -F "$dev/Library/Frameworks" \
        -I "$dev/usr/lib" -L "$dev/usr/lib" -L "$products" \
        -lPolyExchange -lPolyEvaluation -lPolyAutomation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ "$@"
}
cp Scripts/Parity/body-dynamics.swift "$run/main.swift"
compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
"$run/render" "$run/frames" "$@" | tee "$run/controls.log"
python3 Scripts/Parity/body_dynamics_replay.py "$run/frames" "$run/replay.html"
echo "Open $run/replay.html"
if [[ "$*" == *--export* ]]; then
    compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
    "$run/verify" "$run/frames/Morgan.macpoly" "$run/frames/Morgan.glb" | tee "$run/surfaces.log"
fi
