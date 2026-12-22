#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
  echo "Usage: Scripts/Performance/import.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
output="$(cd "$3" && pwd)"
build() {
  local lib="$1/Build/Products/Release" side="$2"
  shift 2
  xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" -O \
    -I Sources/PolyGeometry/include -lPolyExchange -lPolyEvaluation -lPolyStorage -lPolyCore \
    -lPolyGeometry -lc++ -lz "$@" Scripts/Performance/Import.swift -o "$output/$side"
}
build "$1" before -DBASELINE
build "$2" after
for side in before after; do
  echo "$side"
  "$output/$side" | tee "$output/$side.log"
done
