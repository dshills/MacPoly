#!/bin/bash
# Build the same five probes against both sets of Release libraries.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
  echo "Usage: Scripts/Performance/hotspots.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
build() {
  local lib="$1/Build/Products/Release" out="$3/$2"
  mkdir "$out"
  local options=(-swift-version 6 -O -target arm64-apple-macos15.0 -I "$lib" -L "$lib"
    -I Sources/PolyGeometry/include -lPolyExchange -lPolyMetal -lPolyEvaluation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ -lz)
  for tool in Exchange EXR; do
    xcrun swiftc "${options[@]}" "Scripts/Performance/$tool.swift" -o "$out/$tool"
  done
  for tool in Model Spatial; do
    xcrun clang++ -std=c++20 -O3 -mmacosx-version-min=15.0 -I Sources/PolyGeometry/include \
      "Scripts/Performance/$tool.cpp" "$lib/libPolyGeometry.a" -o "$out/$tool"
  done
}
build "$1" before "$3"
build "$2" after "$3"
for side in before after; do
  out="$3/$side"
  echo "$side"
  "$out/Model" > "$out/selection.ids" 2> "$out/selection.log"
  cat "$out/selection.log"
  "$out/Spatial" > "$out/spatial.txt" 2> "$out/spatial.log"
  cat "$out/spatial.log"
  "$out/Exchange" "$out" | tee "$out/obj.log"
  "$out/EXR" | tee "$out/exr.log"
  grep '^EXR SHA256 ' "$out/exr.log" > "$out/exr.sha256"
done
for file in selection.ids spatial.txt grid.obj exr.sha256; do
  cmp "$3/before/$file" "$3/after/$file"
done
echo "Selection IDs, ray hits, inspection results, OBJ bytes and EXR file digests matched."
