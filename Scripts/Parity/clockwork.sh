#!/bin/bash
# Original animated still life, both native and Blender editable.
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/Release"
cli="$products/macpoly"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lz -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
    Scripts/Parity/studio_mesh.swift Scripts/Parity/clockwork.swift -o "$out/clockwork"
"$out/clockwork" "$out"
scene="$out/Clockwork.macpoly"
"$cli" blend save "$scene" "$out/Clockwork.blend" --accept-losses >"$out/save.json"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec \
    "$out/Clockwork.blend" --threads 1 --python-exit-code 1 --python Scripts/Parity/clockwork_blender.py -- "$out/check.json"
"$cli" render "$scene" --clip Orbit --range 0:143 --width 960 --height 768 --format mp4 \
    --engine pathtracer --spp 32 --bounces 5 --output "$out/Clockwork.mp4" --json >"$out/motion.json"
"$cli" render-tiles "$scene" --frame 8 --width 1600 --height 1280 --spp 144 --bounces 8 --tile-size 128 \
    --checkpoint-dir "$out/tiles" --output "$out/Clockwork.png" --json >"$out/print.json"
