#!/bin/bash
# Usage: bash Scripts/Parity/layers.sh path/to/new-folder [Release|Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/layers_blender.py | tee "$out/blender.txt"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lz -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/layers.swift -o "$out/layers"
"$out/layers" | tee "$out/macpoly.txt"
