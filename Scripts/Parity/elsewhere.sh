#!/bin/bash
# Usage: bash Scripts/Parity/elsewhere.sh path/to/output-directory [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/elsewhere.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/elsewhere.swift -o "$work/elsewhere"
mkdir "$1"
"$work/elsewhere" "$1"
