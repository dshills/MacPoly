#!/bin/bash
# Puts the material library into a folder: make_materials.sh <macpoly tool> <folder>
# Drawing takes a while, so finished libraries are kept in a cache that all copies of the source share.
# A change to any file that decides how the materials look makes a new one.
set -euo pipefail
tool=$1 out=$2
cd "$(dirname "$0")/.."
version=$(cat Sources/PolyGeometry/src/pg_synth*.?pp Sources/PolyGeometry/src/pg_jpeg.cpp Sources/PolyCore/RealMaterials.swift Sources/PolyCore/RealMaterialLibrary.swift \
  Sources/PolyCore/RealSize.swift Sources/MacPolyCLI/MaterialsCommand.swift | shasum -a 256 | cut -c1-16)
cache="$HOME/Library/Caches/MacPoly/Materials" made="$HOME/Library/Caches/MacPoly/Materials/$version"
mkdir -p "$cache" "$out"
if [ ! -d "$made" ]; then
  # Finished elsewhere and moved into place, so that a stopped build leaves nothing half done.
  work=$(mktemp -d "$cache/making.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  "$tool" make-materials --output "$work"
  mv "$work" "$made" 2>/dev/null || [ -d "$made" ]
fi
touch "$made"
# Keep the three newest, and leave libraries alone that another build may be reading.
ls -dt "$cache"/[0-9a-f]* 2>/dev/null | tail -n +4 | while read -r old; do
  if [ -n "$(find "$old" -maxdepth 0 -mmin +60)" ]; then rm -rf "$old"; fi
done
for project in "$made"/*.macpoly; do
  name=$(basename "$project")
  if ! diff -rq "$project" "$out/$name" >/dev/null 2>&1; then
    rm -rf "$out/.$name.new"
    cp -Rp "$project" "$out/.$name.new"
    rm -rf "${out:?}/$name"
    mv "$out/.$name.new" "$out/$name"
  fi
done
for project in "$out"/*" Materials.macpoly"; do
  if [ -e "$project" ] && [ ! -e "$made/$(basename "$project")" ]; then rm -rf "$project"; fi
done
