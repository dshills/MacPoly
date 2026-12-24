#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ "$#" -ne 2 ]; then
  echo "Usage: Scripts/Performance/rigging.sh RELEASE_DERIVED_DATA OUTPUT_FILE" >&2
  exit 2
fi
lib="$1/Build/Products/Release"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
  -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Performance/Rigging.swift -o "$2"
"$2"
