#!/bin/bash
# Run the same geometry fixtures with the previous and current Release products.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
    echo "Usage: Scripts/Performance/modeling.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
    exit 2
fi
mkdir "$3"
for tool in Weld Similar Regions Bridge Islands; do
    for side in before after; do
        lib="$2/Build/Products/Release"
        options=()
        if [[ "$side" == before ]]; then
            lib="$1/Build/Products/Release"
            options=(-DBASELINE)
        fi
        name="$3/$tool-$side"
        xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
            -I Sources/PolyGeometry/include ${options[@]+"${options[@]}"} -lPolyCore -lPolyGeometry -lc++ -lz \
            "Scripts/Performance/$tool.swift" -o "$name"
        echo "$tool $side"
        "$name" | tee "$name.log"
    done
done
