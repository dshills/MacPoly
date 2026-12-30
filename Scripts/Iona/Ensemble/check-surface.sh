#!/bin/bash
# Developer check on saved Head II portrait performances, with a local MacPoly build.
set -euo pipefail
if [[ $# -lt 4 ]]; then
    echo 'Usage: check-surface.sh products "first key" "second key" project.macpoly [...]' >&2
    exit 64
fi
root=$(cd "$(dirname "$0")/../../.." && pwd)
products=$1
shift
mkdir -p "$root/.build"
scratch=$(mktemp -d "$root/.build/surface-check.XXXXXXXX")
echo "Surface check in $scratch"
xcrun swiftc -parse-as-library -O -swift-version 5 -j 2 -module-cache-path "$scratch/modules" \
    -I "$products" -I "$root/Sources/PolyGeometry/include" -L "$products" \
    "$root/Scripts/Iona/Ensemble/SurfaceCheck.swift" -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore \
    -lPolyGeometry -lc++ -lz -o "$scratch/check"
"$scratch/check" "$@"
