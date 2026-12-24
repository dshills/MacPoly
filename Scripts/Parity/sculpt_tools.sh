#!/bin/bash
# Usage: bash Scripts/Parity/sculpt_tools.sh /path/to/Hazel.macpoly [Release|Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/sculpt_tools.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyStorage -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
    Scripts/Parity/sculpt_tools.swift -o "$work/sculpt_tools"
"$work/sculpt_tools" "$1"
