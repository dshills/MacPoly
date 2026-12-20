#!/bin/bash
# Usage: bash Scripts/Parity/studio_raster.sh path/to/output-directory [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/studio_raster.XXXXXX")
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyMetal -lz -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/studio_raster.swift -o "$work/studio_raster"
"$work/studio_raster" "$1"
