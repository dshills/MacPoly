#!/bin/bash
# Usage: bash Scripts/Parity/exchange_profiles.sh path/to/new-output [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products=".build/DerivedData/Build/Products/${2:-Release}"
mkdir "$1"
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
  -module-cache-path .build/ParitySwiftCache -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyExchange -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/exchange_profiles.swift -o "$1/author"
"$1/author" "$1"
NODE_PATH="${NODE_PATH:-}:$PWD/.build/parity/tools/node_modules" node Scripts/Parity/exchange_profiles.cjs "$1"
for asset in "$1/"*.usd*; do /usr/bin/usdchecker "$asset" > "$asset.check.txt" 2>&1; done
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --python-exit-code 1 --python Scripts/Parity/exchange_profiles.py -- "$1"
python3 Scripts/Parity/exchange_incoming.py "$products/macpoly" "$1"
