#!/bin/bash
# Usage: bash Scripts/Parity/whirlpool.sh path/to/output-directory [Debug|Release] [1|96]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/whirlpool.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyJobs -lPolyMetal -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/whirlpool.swift -o "$work/whirlpool"
mkdir "$1"
python3 Scripts/Parity/whirlpool.py "$1/Whirlpool.spz"
"$products/macpoly" exchange import "$1/Whirlpool.spz" --output "$1/Whirlpool.macpoly"
"$products/macpoly" splats "$1/Whirlpool.macpoly" "$1/Extracted.spz"
cmp "$1/Whirlpool.spz" "$1/Extracted.spz"
"$work/whirlpool" "$1" "${3:-96}"
