#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/Debug"
mkdir -p .build/portraitmotion
run="$(mktemp -d "$PWD/.build/portraitmotion/review.XXXXXX")"
echo "Studio review in $run"
export TMPDIR="$run/"
mode="${2:---baseline}"
extra=()
case "$mode" in
  --baseline|--portrait) source=main.swift; extra=(Sources/PolyMetal/StudioSoftwarePreview.swift) ;;
  --check) source=Check.swift; extra=(-lPolyExchange) ;;
  --metal) source=Realistic.swift; extra=(-lPolyMetal -lPolyExchange) ;;
  *) echo "usage: $0 recipe [--portrait|--check|--metal]" >&2; exit 2 ;;
esac
cp "Scripts/StudioPortrait/$source" "$run/main.swift"
xcrun swiftc -j 2 -O -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$PWD/.build/ModuleCache" -I "$products" -I Sources/PolyGeometry/include \
  -L "$products" "$run/main.swift" "${extra[@]}" \
  -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/replay"
"$run/replay" "$run" "$1" "$mode"
if [[ -f "$run/fps" ]] && command -v ffmpeg >/dev/null; then
  fps=$(cat "$run/fps")
  ffmpeg -loglevel error -f lavfi -i "color=c=0x26313c:s=448x560:r=$fps" \
    -framerate "$fps" -i "$run/frame-%03d.png" -filter_complex "overlay=shortest=1" \
    -c:v libx264 -threads 2 -pix_fmt yuv420p -crf 15 -movflags +faststart "$run/Performance.mp4"
fi
