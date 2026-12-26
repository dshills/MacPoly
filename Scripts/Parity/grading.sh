#!/bin/bash
# Compare the compositor's scene-linear color and coverage against Blender 5.3.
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
    --python-exit-code 1 --python Scripts/Parity/grading_blender.py -- "$out"
xcrun swiftc -swift-version 6 -O -target arm64-apple-macos15.0 -module-cache-path "$out/cache" \
    -I "$lib" -L "$lib" -I Sources/PolyGeometry/include -lPolyJobs -lPolyExchange -lPolyMetal -lPolyEvaluation \
    -lPolyStorage -lPolyCore -lPolyGeometry -lc++ -lz Scripts/Parity/grading.swift -o "$out/native"
"$out/native" "$out" baseline | tee "$out/baseline.txt"
"$out/native" "$out" | tee "$out/results.txt"
grep -q '^Metal power MAE' "$out/results.txt"
