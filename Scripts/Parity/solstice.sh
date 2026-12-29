#!/bin/bash
# Usage: bash Scripts/Parity/solstice.sh path/to/output-directory [Debug|Release] [studio|swatches|room|transit|saved] ...
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
for mode in "${@:3}"; do
  if [[ "$mode" == saved && ( $# != 3 || -e "$1/Solstice.json" || -L "$1/Solstice.json" ) ]]; then
    echo 'Use saved alone with a fresh output directory' >&2
    exit 2
  fi
done
mkdir -p .build
work=$(mktemp -d "$PWD/.build/solstice.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/solstice.swift -o "$work/solstice"
mkdir -p "$1"
if [[ "${3:-}" == saved ]]; then
  "$work/solstice" "$1" saved
  exit
fi
resources="${BLENDER_RESOURCES:-/Applications/Blender.app/Contents/Resources/5.3}"
"$resources/python/bin/python3.13" Scripts/Parity/film_color.py "$resources/datafiles/colormanagement/config.ocio" "$1/agx.json" --size 33
if [[ $# -lt 3 ]]; then
  "$work/solstice" "$1" studio
else
  for mode in "${@:3}"; do "$work/solstice" "$1" "$mode"; done
fi
