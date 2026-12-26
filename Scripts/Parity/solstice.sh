#!/bin/bash
# Usage: bash Scripts/Parity/solstice.sh path/to/output-directory [Debug|Release] [studio|swatches|room|transit] ...
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/solstice.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/solstice.swift -o "$work/solstice"
mkdir -p "$1"
resources="${BLENDER_RESOURCES:-/Applications/Blender.app/Contents/Resources/5.3}"
"$resources/python/bin/python3.13" Scripts/Parity/film_color.py "$resources/datafiles/colormanagement/config.ocio" "$1/agx.json" --size 33
if [[ $# -lt 3 ]]; then
  "$work/solstice" "$1" studio
else
  for mode in "${@:3}"; do "$work/solstice" "$1" "$mode"; done
fi
