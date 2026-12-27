#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: Scripts/Performance/storybook.sh BUILD_PRODUCTS OUTPUT_EXECUTABLE [RUNS]" >&2
  exit 2
fi
lib="$1"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
  -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyJobs -lPolyGeometry -lc++ -lz \
  Scripts/Performance/Storybook.swift -o "$2"
SWIFT_DETERMINISTIC_HASHING=1 "$2" "${3:-3}"
