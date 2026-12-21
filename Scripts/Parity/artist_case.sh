#!/bin/bash
# Build the artist regression against already-built MacPoly libraries.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: bash Scripts/Parity/artist_case.sh new.macpoly [Debug|Release]" >&2
    exit 2
fi
products="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/artist-case.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -D ARTIST_CASE -module-cache-path "$work/cache" \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/enclosure.swift Scripts/Parity/artist_case.swift -o "$work/artist-case"
"$work/artist-case" "$1"
"$products/macpoly" validate "$1" --json
