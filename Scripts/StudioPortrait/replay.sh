#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/Debug"
mkdir -p .build/portraitmotion
run="$(mktemp -d "$PWD/.build/portraitmotion/review.XXXXXX")"
echo "Studio review in $run"
export TMPDIR="$run/"
xcrun swiftc -j 2 -O -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$PWD/.build/ModuleCache" -I "$products" -I Sources/PolyGeometry/include \
  -L "$products" Scripts/StudioPortrait/main.swift Sources/PolyMetal/StudioSoftwarePreview.swift \
  -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/replay"
"$run/replay" "$run" "$1"
if command -v ffmpeg >/dev/null; then
  fps=$(cat "$run/fps")
  ffmpeg -loglevel error -f lavfi -i "color=c=0x26313c:s=448x560:r=$fps" \
    -framerate "$fps" -i "$run/frame-%03d.png" -filter_complex "overlay=shortest=1" \
    -c:v libx264 -threads 2 -pix_fmt yuv420p -crf 15 -movflags +faststart "$run/Performance.mp4"
fi
