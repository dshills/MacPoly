#!/bin/bash
# Compare two existing Release products using the same harness. The first
# product can predate SceneEvaluator.reproject. The second must support it.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
  echo "Usage: Scripts/Performance/compare.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
output="$(cd "$3" && pwd)"
build() {
  local lib="$1/Build/Products/Release" out="$output/$2"
  mkdir "$out"
  local options=(-swift-version 6 -O -target arm64-apple-macos15.0 -I "$lib" -L "$lib"
    -I Sources/PolyGeometry/include -lPolyMetal -lPolyEvaluation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ -lz)
  xcrun swiftc "${options[@]}" Scripts/Performance/Orbit.swift ${3:-} -o "$out/orbit"
  xcrun swiftc "${options[@]}" Scripts/Performance/Film.swift -o "$out/film"
  xcrun clang++ -std=c++20 -O3 -mmacosx-version-min=15.0 -I Sources/PolyGeometry/include \
    Scripts/Performance/Mesh.cpp "$lib/libPolyGeometry.a" -o "$out/mesh"
}
build "$1" before -DBASELINE
build "$2" after
for side in before after; do
  out="$output/$side"
  echo "$side"
  "$out/orbit" "$out"
  "$out/film" "$out"
  (cd "$out"; ./mesh > mesh-hashes.txt 2> mesh.log; cat mesh.log)
done
for file in "$output/before/"{orbit.bgra,*.rgba,decoded.json,mesh-hashes.txt,*.indices,*.vertices}; do
  cmp "$file" "$output/after/$(basename "$file")"
done
echo "Orbit pixels, raster pixels, decoded PNGs, mesh hashes, display vertices and indices matched."
