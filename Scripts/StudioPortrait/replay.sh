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
  --baseline|--portrait|--paired) source=main.swift; extra=(Sources/PolyMetal/StudioSoftwarePreview.swift) ;;
  --check) source=Check.swift; extra=(-lPolyExchange) ;;
  --metal|--stage-check) source=Realistic.swift; extra=(-lPolyMetal -lPolyExchange) ;;
  *) echo "usage: $0 recipe [--portrait|--paired|--check|--stage-check|--metal]" >&2; exit 2 ;;
esac
cp "Scripts/StudioPortrait/$source" "$run/main.swift"
xcrun swiftc -j 2 -O -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$PWD/.build/ModuleCache" -I "$products" -I Sources/PolyGeometry/include \
  -L "$products" "$run/main.swift" "${extra[@]}" \
  -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/replay"
"$run/replay" "$run" "$1" "$mode"
if [[ -f "$run/fps" ]] && command -v ffmpeg >/dev/null; then
  fps=$(cat "$run/fps")
  size=448x560
  filter="overlay=shortest=1"
  extra=()
  if [[ "$mode" == --paired ]]; then
    size=900x560
    extra=(-framerate "$fps" -i "$run/head-%03d.png")
    filter="[0:v][1:v]overlay=shortest=1[base];[base][2:v]overlay=452:0:shortest=1"
  fi
  ffmpeg -loglevel error -filter_complex_threads 1 -f lavfi -i "color=c=0x26313c:s=$size:r=$fps" \
    -framerate "$fps" -i "$run/frame-%03d.png" "${extra[@]}" -filter_complex "$filter" \
    -c:v libx264 -threads 2 -pix_fmt yuv420p -crf 15 -movflags +faststart "$run/Performance.mp4"
fi
