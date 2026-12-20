#!/bin/bash
# Usage: bash Scripts/Parity/alpenglow.sh path/to/output-directory [Debug|Release] [1|48]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/alpenglow.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyJobs -lPolyMetal -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/alpenglow.swift -o "$work/alpenglow"
mkdir "$1"
python3 Scripts/Parity/alpenglow.py "$1"
"$work/alpenglow" "$1" "${3:-48}"
