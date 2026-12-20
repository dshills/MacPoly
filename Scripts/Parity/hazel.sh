#!/bin/bash
# Usage: bash Scripts/Parity/hazel.sh path/to/new.macpoly [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/hazel.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/hazel.swift -o "$work/hazel"
"$work/hazel" "$1"
