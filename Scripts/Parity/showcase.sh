#!/bin/bash
# Assemble a portable edit from the repository's stills, movies and score.
set -eu
cd "$(dirname "$0")/../.."
out=$1
mkdir "$out"
bin="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
    -I "$bin" -L "$bin" -I Sources/PolyGeometry/include \
    -lPolyJobs -lPolyMetal -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
    Scripts/Parity/showcase.swift -o "$out/showcase"
mkdir "$out/Media"
for asset in docs/milestones/*.{png,mp4,mov}; do cp "$asset" "$out/Media/"; done
python3 Scripts/Parity/score.py "$out/Media/P16-Score.wav"
"$out/showcase" "$out/Media" "$out/Print"
