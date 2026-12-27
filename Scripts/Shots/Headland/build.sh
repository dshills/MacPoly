#!/bin/bash
set -eu
cd "$(dirname "$0")/../../.."
run="${MACPOLY_SHOT_DIR:-$PWD/.build/cliff}"
mkdir -p "$run"/{module,tmp}
export TMPDIR="$run/tmp/"
p="${1:?Supply the Release products directory}"
cat Scripts/Shots/Headland/{Scene,Sky,Sea,Wind,Rock,Marram,Gulls,Save}.swift > "$run/main.swift"
xcrun swiftc -j 2 -swift-version 5 -O -target arm64-apple-macos15.0 -module-cache-path "$run/module" -I "$p" -L "$p" "$run/main.swift" -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/make"
cd "$run"
if [ -e Saltwind.macpoly ] || [ -e Iona.mpcharacter ] || [ -e Firelight.hdr ]; then
    previous=$(mktemp -d "$PWD/review.XXXXXX")
    for part in Saltwind.macpoly Iona.mpcharacter Firelight.hdr; do
        if [ -e "$part" ]; then mv "$part" "$previous/"; fi
    done
fi
./make
