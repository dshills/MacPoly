#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?Pass a new output directory}
mkdir -p "$(dirname "$out")"
mkdir "$out"
out=$(cd "$out" && pwd)
mkdir "$out/profile"
lib=${PRODUCTS:-.build/DD/Build/Products/Release}
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" "$blender" --background --factory-startup \
    --disable-autoexec -t 1 --python-exit-code 1 --python Scripts/Parity/flat_faces_blender.py -- "$out/ref.json"
for stage in before after; do
    flags=(-D FLAT_FACES)
    products="$lib"
    if [[ $stage = before ]]; then
        flags=(-D BASELINE)
        products=${BASELINE_PRODUCTS:-$lib}
    fi
    xcrun swiftc -O -parse-as-library -target arm64-apple-macos15.0 -swift-version 6 \
        -module-cache-path "$out/cache" -I "$products" -I Sources/PolyGeometry/include -L "$products" \
        -lPolyCore -lPolyGeometry -lc++ -lz Scripts/Parity/flat_faces.swift "${flags[@]}" -o "$out/probe"
    "$out/probe" "$out/ref.json" "$out/$stage.json"
done
