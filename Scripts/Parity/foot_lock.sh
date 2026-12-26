#!/bin/bash
set -euo pipefail
: "${1:?Choose a fresh output directory}"
lib="$(cd "${2:?Choose MacPoly products}" && pwd -P)"
old="$(cd "${BASELINE_PRODUCTS:-$lib}" && pwd -P)"
mkdir "$1"
out="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/../.."
for pass in before after; do
    use="$lib"
    args=(-D CURRENT)
    if [[ "$pass" == before ]]; then
        args=(-D BASELINE)
        use="$old"
    fi
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$out/cache" \
        -I "$use" -L "$use" -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyCore -lPolyGeometry \
        -lc++ -lz "${args[@]}" Scripts/Parity/foot_lock.swift -o "$out/$pass"
    "$out/$pass" "$out/$pass.json"
done
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 1 --factory-startup --disable-autoexec \
    --python-exit-code 1 --python Scripts/Parity/foot_lock_blender.py -- "$out"
