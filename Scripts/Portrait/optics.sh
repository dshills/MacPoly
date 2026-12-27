#!/bin/bash
# Native Studio eye study, using matching MacPoly libraries on Apple silicon.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$root/.build/Portrait/optical-review"
if [[ "${1:-}" == build ]]; then
    cd "$root"
    : "${PRODUCTS:?Set PRODUCTS to the matching MacPoly Build/Products directory}"
    mkdir -p "$work/tmp" "$work/cache"
    export TMPDIR="$work/tmp/" XDG_CACHE_HOME="$work/cache"
    cp Scripts/Portrait/CheckStudioOptics.swift "$work/main.swift"
    xcrun swiftc -j 1 -O -swift-version 6 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$PRODUCTS" -I Sources/PolyGeometry/include -L "$PRODUCTS" \
        "$work/main.swift" Scripts/Portrait/StudioOptics.swift Scripts/Portrait/StudioLashRefit.swift \
        Sources/PolyMetal/StudioSoftwarePreview.swift \
        -lPolyExchange -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry \
        -lc++ -lz -o "$work/check"
    exit 0
fi
if [[ $# -lt 3 || ! -x "$work/check" || ! -f "$2" ]]; then
    echo "Build first, then supply a new output directory, Studio recipe, action and frames." >&2
    exit 1
fi
export TMPDIR="$work/tmp/" XDG_CACHE_HOME="$work/cache" MACPOLY_ISOLATED_DEFAULTS=1
mkdir "$1"
exec "$work/check" "$@"
