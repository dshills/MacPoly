#!/bin/bash
# Run from the IonaStudio source checkout with matching local Debug products.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh <Head-XXI> <new output directory>" >&2;exit 2;fi
here="$(cd "$(dirname "$0")" && pwd)"
source_dir="$(cd "$1" && pwd)"
(cd "$source_dir" && shasum -a 256 -c "$here/sources.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
products="${PRODUCTS:-$PWD/.build/DD/Build/Products/Debug}"
scratch="$(mktemp -d "$PWD/.build/waterline.XXXXXXXX")"
export TMPDIR="$scratch/"
actors=(Kenji Evan Amara Priya)
for part in read apply; do
 xcrun swiftc -j 2 -swift-version 5 -Onone -target arm64-apple-macos15.0 -module-cache-path "$scratch/cache" -I "$products" -I Sources/PolyGeometry/include -L "$products" "$here/$part.swift" -lPolyMetal -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$scratch/$part"
done
"$scratch/read" "$source_dir" "$scratch" "${actors[@]}"
"${PYTHON:-python3}" "$here/waterline.py" "$scratch" "${actors[@]}"
for actor in "${actors[@]}"; do
 mkdir "$out/$actor"
 "$scratch/apply" "$source_dir/$actor/$actor.macpoly" "$scratch/$actor" "$out/$actor/$actor.macpoly"
done
