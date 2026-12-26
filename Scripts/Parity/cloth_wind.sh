#!/bin/bash
# Run from the project root with Debug testable products and a new output folder.
# Compile just the solver with optimization. All three source files must match
# the specified products. Timings exclude Swift compilation and mesh construction.
set -euo pipefail
products=${1:?Supply Debug products directory}
out=${2:?Supply a new output directory}
mkdir "$out"
cp Scripts/Parity/cloth_wind.swift "$out/main.swift"
for f in Sources/PolyEvaluation/Physics/Cloth{Body,Contacts,Topology}.swift; do
    { echo '@testable import PolyEvaluation'; cat "$f"; } >"$out/${f##*/}"
done
xcrun --sdk macosx swiftc -swift-version 6 -O -whole-module-optimization \
    -module-cache-path "$out/cache" -I "$products" -L "$products" \
    -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyCore -lPolyGeometry \
    -lc++ -lz "$out"/*.swift -o "$out/cloth"
"$out/cloth" "$out/positions.json"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup \
    --disable-autoexec --python-exit-code 1 --python Scripts/Parity/cloth_wind.py
