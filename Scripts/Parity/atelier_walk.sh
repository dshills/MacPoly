#!/bin/bash
# Sample the native Atelier walk and compare the selected GLB in background Blender.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Supply the studio Carry.macpoly}"
: "${2:?Choose a fresh evidence directory}"
: "${3:?Supply the matching MacPoly build products directory}"
mkdir "$2"
run=$(cd "$2" && pwd -P)
products=$(cd "$3" && pwd -P)
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyStorage -lPolyExchange -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz \
    Scripts/Parity/atelier_walk.swift -o "$run/sample"
"$run/sample" "$1" "$run/reference.json"
"$products/macpoly" export "$1" --format glb --clip "Alice Carry Walk" --output "$run/Walk.glb" \
    --allow-loss animation --allow-loss lighting --allow-loss materials --json > "$run/export.json"
mkdir "$run/profile"
export BLENDER_USER_RESOURCES="$run/profile" HOME="$run/profile" TMPDIR="$run/profile"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
    --threads 3 --python-exit-code 1 --python Scripts/Parity/blender_guard.py --python Scripts/Parity/rig_consumer.py \
    -- "$run/Walk.glb" "$run/consumer.json" --reference "$run/reference.json" --action "Alice Carry Walk" \
    --fps 30 --frames 28 --joints 158 --shapes 22
