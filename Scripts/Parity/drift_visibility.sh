#!/bin/bash
# Usage: bash Scripts/Parity/drift_visibility.sh /path/to/completed/Drift/Repeat [Distance|Aurora] [frame] [count]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/Release"
binary=".build/ParitySwiftCache/drift-visibility"
mkdir -p .build/ParitySwiftCache
xcrun swiftc -swift-version 6 -O -target arm64-apple-macos15.0 -module-cache-path .build/ParitySwiftCache \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/drift_visibility.swift -o "$binary"
"$binary" docs/milestones/P11-Drift.macpoly "$@"
