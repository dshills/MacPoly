#!/bin/bash
# Keep peak resident geometry small in a long sequence of animated meshes.
set -eu
cd "$(dirname "$0")/../../.."
cd "${MACPOLY_SHOT_DIR:-$PWD/.build/cliff}"
cli="/Applications/MacPoly.app/Contents/Helpers/macpoly"
"$cli" validate Saltwind.macpoly --json > validation.json
output=$(mktemp -d "$PWD/flight.XXXXXX")
echo "$output"
for ((start=0; start<192; start+=16)); do
    "$cli" render Saltwind.macpoly --range "$start:$((start+15))" --format png \
        --width 3840 --height 1632 --samples 4 --output "$output/$start" --prefix sea
done
mkdir "$output/print"
for f in "$output"/[0-9]*/sea-*.png; do ln "$f" "$output/print/"; done
test "$(find "$output/print" -name '*.png' | wc -l)" -eq 192
ffmpeg -loglevel error -framerate 24 -i "$output/print/sea-%04d.png" \
    -vf 'scale=1920:816:flags=lanczos:out_color_matrix=bt709,format=yuv420p' -c:v libx264 \
    -threads 6 -preset medium -crf 14 -colorspace bt709 -color_primaries bt709 \
    -color_trc bt709 -movflags +faststart "$output/Saltwind.mp4"
