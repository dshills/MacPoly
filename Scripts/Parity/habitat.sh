#!/bin/bash
# bash Scripts/Parity/habitat.sh fresh/output/directory [Release|Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
work=$(mktemp -d "$PWD/.build/habitat.XXXXXX")
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O -j 2 \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyJobs -lPolyMetal -lz -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  -framework ModelIO -framework SceneKit -framework ImageIO -framework CoreGraphics \
  Scripts/Parity/habitat.swift -o "$work/habitat"
"$work/habitat" docs/milestones/P08-Hazel.macpoly "${1:?Supply a fresh output directory}"
