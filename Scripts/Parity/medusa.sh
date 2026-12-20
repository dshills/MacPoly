#!/bin/bash
# Usage: bash Scripts/Parity/medusa.sh path/to/output-directory [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/medusa.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/medusa.swift -o "$work/medusa"
"$work/medusa" "$1" "${3:-author}"
