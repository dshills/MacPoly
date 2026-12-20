#!/bin/bash
# Usage: bash Scripts/Parity/brushes.sh /path/to/Hazel.macpoly [Release|Debug] [repetitions] [off|mirror]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/brushes.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyStorage -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
    Scripts/Parity/brushes.swift Sources/MacPolyCLI/BenchmarkFixtures.swift -o "$work/brushes"
"$work/brushes" "$1" "${3:-1}" "${4:-off}"
