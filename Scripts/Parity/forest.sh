#!/bin/bash
# Usage: bash Scripts/Parity/forest.sh path/to/new.macpoly [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/forest.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/forest.swift -o "$work/forest"
"$work/forest" "$1"
