#!/bin/bash
# Usage: bash Scripts/Parity/enclosure.sh path/to/new.macpoly [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/enclosure.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/enclosure.swift -o "$work/enclosure"
"$work/enclosure" "$1"
