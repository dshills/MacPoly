#!/bin/bash
# Use the old APIs on the baseline. Include delivery preflight and GPU fences.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ "$#" -ne 3 ]; then
  echo "Usage: Scripts/Performance/studio.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
output="$(cd "$3" && pwd)"
build() {
  local lib="$1/Build/Products/Release" out="$output/$2"
  shift 2
  mkdir "$out"
  for name in Delivery Paint; do
    xcrun swiftc -swift-version 6 -O -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
      -I Sources/PolyGeometry/include -lPolyJobs -lPolyExchange -lPolyMetal -lPolyEvaluation \
      -lPolyStorage -lPolyCore -lPolyGeometry -lc++ -lz "$@" "Scripts/Performance/$name.swift" -o "$out/$name"
  done
}
build "$1" before -DBASELINE
build "$2" after
for side in before after; do
  out="$output/$side"
  echo "$side"
  "$out/Delivery" | tee "$out/delivery.txt"
  "$out/Paint" "$out" | tee "$out/paint.txt"
done
cmp "$output/before/paint.bgra" "$output/after/paint.bgra"
cmp "$output/before/paint.png" "$output/after/paint.png"
echo "Paint preview and saved PNG match exactly."
