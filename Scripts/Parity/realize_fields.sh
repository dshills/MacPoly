#!/bin/bash
# Compare the previous range-only workaround to one field on the same optimized libraries.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Choose a new evidence directory}"
: "${2:?Supply optimized Swift products for PolyCore and PolyEvaluation}"
mkdir "$1"
run="$(cd "$1" && pwd -P)"
swift="$(cd "$2" && pwd -P)"
geometry="$(cd "${3:-$swift}" && pwd -P)"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
  -I "$swift" -I Sources/PolyGeometry/include "$swift/libPolyEvaluation.a" "$swift/libPolyCore.a" \
  "$geometry/libPolyGeometry.a" -lc++ -lz Scripts/Parity/realize_fields.swift -o "$run/native"
export BLENDER_USER_CONFIG="$run/config" BLENDER_USER_SCRIPTS="$run/scripts"
mkdir "$BLENDER_USER_CONFIG" "$BLENDER_USER_SCRIPTS"
{
  "$run/native" --ranges
  "$run/native"
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
    --threads 1 --python-exit-code 1 --python Scripts/Parity/realize_fields_blender.py
} | tee "$run/report.txt"
