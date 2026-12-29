#!/bin/bash
set -eu
cd "$(dirname "$0")/../../.."
run="${MACPOLY_SHOT_DIR:-$PWD/.build/cliff}"
mkdir -p "$run"/{module,tmp}
export TMPDIR="$run/tmp/"
p="${1:?Supply the Release products directory}"
if [ "$#" -gt 1 ]; then
    original="$(cd "$2" && pwd -P)"
    if [ "$original" = "$(cd "$run" && pwd -P)/Saltwind.macpoly" ]; then
        echo "Choose a separate MACPOLY_SHOT_DIR for the new take." >&2
        exit 1
    fi
    recipe="${3:-$(dirname "$original")/Iona.mpcharacter}"
    recipe="$(cd "$(dirname "$recipe")" && pwd -P)/$(basename "$recipe")"
    cat Scripts/Shots/Headland/{Common,Retake,Hair,Save}.swift > "$run/main.swift"
else
    cat Scripts/Shots/Headland/{Common,Scene,Sky,Sea,Wind,Hair,Rock,Marram,Gulls,Save}.swift > "$run/main.swift"
fi
xcrun swiftc -j 2 -swift-version 5 -O -target arm64-apple-macos15.0 -module-cache-path "$run/module" -I "$p" -L "$p" "$run/main.swift" -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/make"
cd "$run"
if [ -e Saltwind.macpoly ] || [ -e Iona.mpcharacter ] || [ -e Firelight.hdr ]; then
    previous=$(mktemp -d "$PWD/review.XXXXXX")
    for part in Saltwind.macpoly Iona.mpcharacter Firelight.hdr; do
        if [ -e "$part" ]; then mv "$part" "$previous/"; fi
    done
fi
./make "${original:-}" "${recipe:-}"
