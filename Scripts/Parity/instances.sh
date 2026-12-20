#!/bin/bash
# Usage: bash Scripts/Parity/instances.sh path/to/new-output [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
mkdir "$1"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/instances.swift Sources/MacPolyCLI/BenchmarkFixtures.swift -o "$1/instances"
for count in 100000 1000000; do
  "$1/instances" "$count" "$1/$count"
done
