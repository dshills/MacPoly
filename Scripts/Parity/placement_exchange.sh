#!/bin/bash
# Usage: bash Scripts/Parity/placement_exchange.sh path/to/new-output [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
mkdir "$1"
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
  -module-cache-path .build/ParitySwiftCache -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyExchange -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/placement_exchange.swift -o "$1/author"
"$1/author" "$1"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup \
  --python-exit-code 1 --python Scripts/Parity/placement_consumer.py -- "$1"
