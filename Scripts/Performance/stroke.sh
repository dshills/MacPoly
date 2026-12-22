#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ "$#" -ne 3 ]; then
  echo "Usage: Scripts/Performance/stroke.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
output="$(cd "$3" && pwd)"
run() {
  local lib="$1/Build/Products/Release" name="$2"
  xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
    -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lc++ -lz \
    Scripts/Performance/Stroke.swift -o "$output/$name"
  echo "$name"
  "$output/$name" "$output/$name.sha256" | tee "$output/$name.log"
}
run "$1" before
run "$2" after
cmp "$output/before.sha256" "$output/after.sha256"
echo "All six PNG digests matched. Every undo and redo restored the exact image."
