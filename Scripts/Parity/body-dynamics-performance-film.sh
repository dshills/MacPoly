#!/bin/bash
# The Studio preview is on the left and the delivered GLB on the right.
# Frame order is unchanged. Play at 1/3 speed to see the wink and the cuffs.
set -euo pipefail
cd "$1"
args=()
for angle in body detail; do
    for scene in preview reimport; do
        args+=(-threads 1 -framerate 10 -i "$scene/$angle-%03d.png")
    done
done
count=$(find preview -name 'body-*.png' | wc -l | tr -d ' ')
test "$count" -gt 0
for angle in body detail; do
    for scene in preview reimport; do
        test "$(find "$scene" -name "$angle-*.png" | wc -l)" -eq "$count"
    done
done
ffmpeg -nostdin -loglevel error -filter_complex_threads 1 -f lavfi -i color=c=0x26313c:s=772x964:r=10 \
    "${args[@]}" -filter_complex \
    '[0:v][1:v]overlay=0:0:shortest=1[a];[a][2:v]overlay=388:0:shortest=1[b];[b][3:v]overlay=0:484:shortest=1[c];[c][4:v]overlay=388:484:shortest=1' \
    -c:v libx264 -threads 1 -pix_fmt yuv420p -crf 15 -movflags +faststart Matched.mp4
