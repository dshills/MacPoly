#!/bin/bash
# bash Scripts/Parity/final_shot.sh NEW_OUTPUT [--pilot]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root="${MACPOLY_ROOT:-$(cd "$here/../.." && pwd)}"
products="${PRODUCTS:-$root/.build/DerivedData/Build/Products/Release}"
target="${1:?Choose a new output directory}"
mkdir -p "$(dirname "$target")"
work=$(mktemp -d "$(dirname "$target")/.shot.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -module-cache-path "$work/modules" -I "$products" -L "$products" -I "$root/Sources/PolyGeometry/include" \
  -lPolyJobs -lPolyMetal -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
  -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  "$here/final_shot.swift" -o "$work/shot"
"$work/shot" "$root/docs/milestones/P13-Signal" "$@"
