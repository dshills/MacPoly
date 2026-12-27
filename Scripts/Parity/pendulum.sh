#!/bin/bash
# Usage: bash Scripts/Parity/pendulum.sh path/to/new-folder [Release|Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/pendulum_blender.py -- "$out/bounds.json"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lz -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/pendulum.swift -o "$out/pendulum"
"$out/pendulum" "$out"
"$products/macpoly" blend save "$out/Model.macpoly" "$out/Model.blend" --accept-losses > "$out/save.json"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec \
  "$out/Model.blend" --threads 1 --python-exit-code 1 --python Scripts/Parity/pendulum_blender.py \
  -- "$out/bounds.json" "$out/reopened.json"
