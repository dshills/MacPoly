#!/bin/bash
# bash Scripts/Parity/iris.sh path/to/new-directory
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/Release"
cli="$products/macpoly"
py="${BLENDER_PYTHON:-/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13}"
if [[ "${2:-}" != --render-only ]]; then
    mkdir "$1"
    out=$(cd "$1" && pwd)
    xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
        -I "$products" -L "$products" -I Sources/PolyGeometry/include \
        -lz -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
        Scripts/Parity/studio_mesh.swift Scripts/Parity/iris.swift -o "$out/iris"
    "$out/iris" "$out"
    "$cli" blend save "$out/Iris.macpoly" "$out/Iris.blend" --accept-losses >"$out/save.json"
    mkdir "$out/profile"
    HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
        "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec \
        "$out/Iris.blend" --python-exit-code 1 --python Scripts/Parity/iris_blender.py -- "$out"
    "$cli" blend convert "$out/Returned.blend" "$out/FromBlender.macpoly" --accept-losses >"$out/reimport.json"
    "$out/iris" "$out" resaved
fi
out=$(cd "$1" && pwd)
for scene in Iris RoundTrip; do
    "$cli" render-tiles "$out/$scene.macpoly" --width 640 --height 448 --spp 96 --bounces 8 \
        --tile-size 128 --no-denoise --output "$out/$scene.exr" --json >"$out/$scene.json"
done
"$py" Scripts/Parity/studio_compare.py "$out/Iris.exr" "$out/RoundTrip.exr" >"$out/compare.json"
cat "$out/compare.json"
"$cli" render-tiles "$out/Iris.macpoly" --width 1600 --height 1120 --spp 192 --bounces 8 \
    --tile-size 128 --checkpoint-dir "$out/tiles" --output "$out/Iris.png" --json >"$out/print.json"
