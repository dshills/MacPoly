#!/bin/bash
# Same portrait, same two files, three entry points. Run after a testable build.
set -euo pipefail
if [[ $# != 4 ]]; then
    echo 'Usage: check-photos.sh debug-products project.macpoly front.jpg side.jpg' >&2
    exit 64
fi
products=$(cd "$1" && pwd)
source_project=$(cd "$2" && pwd)
front=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
side=$(cd "$(dirname "$4")" && pwd)/$(basename "$4")
cd "$(dirname "$0")/../../.."
scripts=Scripts/Iona/Ensemble
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/fit-check.XXXXXXXX")
echo "Results in $scratch"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1
export CFFIXED_USER_HOME="$scratch/home" MACPOLY_RECOVERY_DIR="$scratch/recovery"
mkdir -p "$CFFIXED_USER_HOME" "$MACPOLY_RECOVERY_DIR"
bin="$products/MacPoly.app/Contents/MacOS"
xcrun swiftc -j 2 -parse-as-library -swift-version 5 -module-cache-path "$scratch/modules" \
    -I "$products" -I Sources/PolyGeometry/include -L "$products" \
    -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/PhotoPanelCheck.swift" -o "$scratch/check"
"$scratch/check" "$source_project" "$scratch/panel" "$front" "$side"
python3 -B "$scripts/photohosts.py" "$products/macpoly" "$source_project" "$front" "$side" \
    "$scratch/clients" --native "$scratch/panel/native.macpoly"
