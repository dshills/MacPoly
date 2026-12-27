#!/bin/bash
# With the focused Debug modules built, generate a fresh comparison under .build.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${MACPOLY_DERIVED_DATA:-$PWD/.build/DD}"
mode="${1:-}"
configuration=Debug
if [[ "$mode" == --timing ]]; then configuration=Release; fi
products="$derived/Build/Products/$configuration"
test -f "$products/libPolyEvaluation.a" || { echo "Build the selected configuration of MacPoly-Focused first." >&2; exit 1; }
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
case "$mode" in
    --session)
        bin="$(cd "$products/MacPoly.app/Contents/MacOS" && pwd)"
        xcrun swiftc -j 2 -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
            -module-cache-path "$run/cache" -I Sources/PolyGeometry/include -I "$products" -L "$products" \
            -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" \
            Scripts/Parity/body-dynamics-session.swift -o "$run/session"
        MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$run/Recovery" HOME="$run" \
            CFFIXED_USER_HOME="$run" "$run/session" | tee "$run/session.log"
        exit 0 ;;
    --timing)
        cp Scripts/Parity/body-dynamics-timing.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/time"
        for side in off on; do "$run/time" "--$side" | tee "$run/$side.log"; done
        "$run/time" --on --paired | tee "$run/paired.log"
        exit 0 ;;
    --lower|--upper)
        shift
        cp "Scripts/Parity/body-dynamics-${mode#--}.swift" "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" != *--measure-only* ]]; then
            python3 Scripts/Parity/body_dynamics_regions.py "$run/frames" "$run/replay.html" "$@"
        fi
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Study.macpoly" "$run/frames/Study.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
    --mask)
        shift
        cp Scripts/Parity/body-dynamics-mask.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" != *--measure-only* ]]; then
            python3 Scripts/Parity/body_dynamics_mask.py "$run/frames" "$run/replay.html"
        fi
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Left.macpoly" "$run/frames/Left.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
    --poses)
        shift
        cp Scripts/Parity/body-dynamics-poses.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Study.macpoly" "$run/frames/Study.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
esac
cp Scripts/Parity/body-dynamics.swift "$run/main.swift"
compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
"$run/render" "$run/frames" "$@" | tee "$run/controls.log"
python3 Scripts/Parity/body_dynamics_replay.py "$run/frames" "$run/replay.html"
echo "Open $run/replay.html"
if [[ "$*" == *--export* ]]; then
    compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
    "$run/verify" "$run/frames/Morgan.macpoly" "$run/frames/Morgan.glb" | tee "$run/surfaces.log"
fi
