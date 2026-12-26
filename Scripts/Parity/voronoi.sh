#!/bin/bash
# Compare a material node bake with an independently rendered Cycles chart.
set -euo pipefail
: "${1:?Choose a new output directory}"
: "${2:?Supply a directory of MacPoly build products}"
mkdir "$1"
out="$(cd "$1" && pwd -P)"
lib="$(cd "$2" && pwd -P)"
cd "$(dirname "$0")/../.."
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
    --python-exit-code 1 --python Scripts/Parity/voronoi_blender.py -- "$out"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$out/cache" \
    -I "$lib" -L "$lib" -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyCore -lPolyGeometry \
    -lc++ -lz Scripts/Parity/voronoi.swift -o "$out/native"
"$out/native" "$out" | tee "$out/results.txt"
grep -q '^blender 425984 texels' "$out/results.txt"
