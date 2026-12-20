#!/bin/bash
# Usage: bash Scripts/Parity/tiles.sh path/to/new-output [Release|Debug] [2048|256]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
mkdir "$1"
xcrun swiftc -parse-as-library -O -swift-version 6 -target arm64-apple-macos15.0 \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
    Scripts/Parity/tiles.swift -o "$1/tiles"
"$1/tiles" "$1" "${3:-2048}"
