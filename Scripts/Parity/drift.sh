#!/bin/bash
# Usage: bash Scripts/Parity/drift.sh path/to/output-directory [Debug|Release] [count|verify]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/drift.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyJobs -lPolyMetal -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/drift.swift -o "$work/drift"
"$work/drift" "$1" "${3:-48}"
