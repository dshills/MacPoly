#!/bin/bash
# Q21. Use a fresh directory containing an authored Solstice.macpoly.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?Supply output directory}
cli=.build/DerivedData/Build/Products/${2:-Release}/macpoly
render() {
    local name=$1
    shift
    /usr/bin/time -l "$cli" render-tiles "$out/Solstice.macpoly" --output "$out/$name.png" \
        --bounces 6 --json "$@" > "$out/$name.json" 2> "$out/$name.log"
    tail -c 335 "$out/$name.json"
}
render fourK --width 3840 --height 2160 --spp 16 --tile-size 320
common=(--width 7680 --height 4320 --spp 4 --no-denoise)
render eightK "${common[@]}" --tile-size 320
render crop "${common[@]}" --tile-size 256 --crop 3631,2089,601,509 --checkpoint-dir "$out/crop-cache"
render resumed "${common[@]}" --tile-size 256 --crop 3631,2089,601,509 --checkpoint-dir "$out/crop-cache"
# Compare all decoded RGBA bytes including boundaries, across two different tile grids.
ffmpeg -v error -i "$out/eightK.png" -vf 'format=rgba,crop=601:509:3631:2089' -f rawvideo - > "$out/reference.rgba"
for image in crop resumed; do
    ffmpeg -v error -i "$out/$image.png" -vf format=rgba -f rawvideo - | cmp "$out/reference.rgba" -
done
python3 - "$out/resumed.json" <<'PY'
import json
import sys
with open(sys.argv[1]) as file:
    metrics = json.load(file)["result"]["metrics"]
assert metrics["totalTiles"] == metrics["resumedTiles"] == 6
print("Exactly matched 601 × 509 RGBA crop, including six verified checkpoint tiles.")
PY
