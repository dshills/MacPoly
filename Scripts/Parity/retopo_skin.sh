#!/bin/bash
# The same guided sleeve in MacPoly's manual workflow, live remesh and Blender.
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/Release"
before="${BEFORE_PRODUCTS:-$products}"
mkdir -p "$1"
out=$(cd "$1" && pwd)
mkdir -p "$out/profile"
function build_transfer() {
    local lib="$1" name="$2"
    shift 2
    xcrun swiftc -swift-version 6 -O -I "$lib" -L "$lib" -I Sources/PolyGeometry/include \
        -module-cache-path "$out/cache" -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
        "$@" Scripts/Parity/retopo_skin.swift -o "$out/$name"
}
build_transfer "$before" manual -DBEFORE
build_transfer "$products" auto
"$out/manual" "$out"
"$out/auto" "$out"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec \
    --threads 3 --python-exit-code 1 --python Scripts/Parity/retopo_skin.py -- "$out" --picture
